import Foundation
import Combine

/// Turns camera attitudes into "which star is in the reticle". The Elite system for that star comes from the
/// bundled offline map (no network). Live EDSM details are fetched only when `requestDetails()` is called,
/// and are cached on disk.
@MainActor
public final class TargetTracker: ObservableObject {
    public enum Details: Equatable {
        case notRequested
        case loading
        case loaded(SystemInfo, cached: Bool)
        case failed(String)
        case notFound            // live check of EDSM also found nothing
    }

    /// A star to draw over the camera feed. `x`/`y` are tangent-plane offsets from the image centre (see `Pointing.tangentOffset`).
    public struct Marker: Identifiable {
        public let star: Star
        public let x: Double, y: Double
        public let isSelected: Bool
        public var id: Int { star.id }
    }

    /// A catalog star drawn by the AR overlay. `hasSystem` = it has a known Elite system in the bundled map.
    public struct SkyDot: Identifiable {
        public let star: Star
        public let x: Double, y: Double
        public let hasSystem: Bool
        public var id: Int { star.id }
    }

    /// A Sun, Moon or planet drawn by the AR overlay.
    public struct BodyDot: Identifiable {
        public let body: SolarSystem.Body
        public let x: Double, y: Double
        public var id: String { body.rawValue }
    }

    /// AR overlay: catalog stars in view down to `skyMagnitudeLimit`. On by default because a phone's live preview
    /// shows few real stars, so the overlay is what you aim with. Costs one pass over the catalog per motion sample.
    @Published public var showSky = true { didSet { if showSky { refreshSky() } else { sky = []; bodies = [] } } }
    @Published public private(set) var sky: [SkyDot] = []
    /// Sun, Moon and planets in view, drawn with the overlay whatever the magnitude limit.
    @Published public private(set) var bodies: [BodyDot] = []
    /// Half-angle of the cone searched for the overlay; must cover the screen diagonal of a phone camera.
    public var skyRadius: Double = 50
    /// Faintest star the overlay draws: about what the naked eye sees from a suburban sky.
    @Published public var skyMagnitudeLimit: Double = 4 { didSet { refreshSky() } }

    @Published public private(set) var markers: [Marker] = []
    @Published public private(set) var candidates: [StarMatch] = []
    @Published public private(set) var selected: Star?
    /// The star's Elite system per the offline map (or after a live check); nil = no Elite system known.
    @Published public private(set) var system: EDSystemRef?
    @Published public private(set) var details: Details = .notRequested
    @Published public private(set) var isLocked = false { didSet { refreshMarkers() } }
    /// While locked: which way to turn to the locked star, degrees clockwise from screen-up. nil when not locked.
    @Published public private(set) var lockBearing: Double?
    @Published public private(set) var aim: (alt: Double, az: Double, ra: Double, dec: Double)?
    @Published public var catalogError: String?
    @Published public private(set) var guideTarget: GuideTarget?
    @Published public private(set) var guide: GuideState?
    @Published public private(set) var guideStatus: GuideStatus = .idle

    public var matchRadius: Double = 3
    public let mapGenerated: String

    private let catalog: StarCatalog?
    private let map: EDSystemMap
    private let client: EDSMClient
    private let store: DetailsStore
    private var task: Task<Void, Never>?
    private var guideToken = 0
    private var attitude: (rotation: [Double], lat: Double, lon: Double, date: Date)?
    /// The last sensor attitude before calibration, so a new calibration can be applied straight away.
    private var rawAttitude: (rotation: [Double], lat: Double, lon: Double, date: Date)?
    /// Degrees the compass reads east of true; subtracted from every heading. The compass is the weak sensor
    /// (tilt comes from gravity and is accurate), and a heading error stays the same whichever way you point.
    @Published public private(set) var headingCorrection: Double = 0
    /// One line about the last calibration, for the screen and the session log.
    @Published public private(set) var calibrationNote: String?
    /// A bright object you could calibrate on, where it is in the sky right now.
    public struct SkyBeacon: Equatable {
        public let name: String
        public let mag: Double
        public let alt: Double, az: Double
    }
    /// What the calibration screen shows while you aim.
    public struct CalibrationAim: Equatable {
        /// The object the edge is within `Calibration.searchRadius` of, which the hold will calibrate on.
        public let target: String?
        /// How far through the hold-still countdown you are (0…1).
        public let progress: Double
        /// Where the top edge points (with the current correction).
        public let edgeAlt: Double, edgeAz: Double
        /// Bright objects above the horizon, brightest first.
        public let beacons: [SkyBeacon]
    }
    /// nil when not calibrating.
    @Published public private(set) var calibrationAim: CalibrationAim?
    /// How long the phone must stay still before a calibration is taken, and how still (degrees).
    public var calibrationHold: TimeInterval = 1.5
    public var calibrationSteadiness: Double = 0.35
    private var calibrationSamples: [(date: Date, edge: Vec3)] = []
    private var bodyCache: (date: Date, dirs: [(SolarSystem.Body, Vec3)])?

    public init(catalog: StarCatalog? = nil, map: EDSystemMap = .loadBundled(), client: EDSMClient = EDSMClient(),
                store: DetailsStore = FileDetailsStore.standard()) {
        if let catalog { self.catalog = catalog }
        else {
            do { self.catalog = try StarCatalog.loadBundled() }
            catch { self.catalog = nil; self.catalogError = "Star catalog failed to load: \(error.localizedDescription)" }
        }
        self.map = map; self.mapGenerated = map.generated; self.client = client; self.store = store
    }

    /// Feed every motion sample. Purely local: no network.
    public func update(rotation: [Double], latitude: Double, longitude: Double, date: Date = Date()) {
        guard let catalog else { return }
        rawAttitude = (rotation, latitude, longitude, date)
        if calibrationAim != nil { calibrationSample(raw: rotation, latitude: latitude, longitude: longitude, date: date) }
        let rotation = Calibration.multiply(rotation, Calibration.heading(headingCorrection))
        attitude = (rotation, latitude, longitude, date)
        if !isLocked {
            let p = Pointing.j2000Direction(rotation: rotation, latitude: latitude, longitude: longitude, date: date)
            aim = (p.alt, p.az, p.ra, p.dec)
            // With the overlay on, only stars it draws can be picked, so nothing unseen gets highlighted.
            let matches = catalog.nearest(to: p.dir, within: matchRadius, maxMagnitude: showSky ? skyMagnitudeLimit : .infinity)
            candidates = matches
            if let top = matches.first?.star { if top.id != selected?.id { select(top) } }
            else if selected != nil { selected = nil; system = nil; details = .notRequested; task?.cancel() }
        }
        refreshMarkers()   // while locked the target stays put but the camera moves, so the highlight follows the star
        refreshGuide()
        refreshSky()
    }

    private func refreshSky() {
        guard showSky else { return }
        sky = skyDots()
        guard let a = attitude else { return }
        // Planets crawl against the stars, so their positions are reused for a minute.
        if bodyCache.map({ abs($0.date.timeIntervalSince(a.date)) > 60 }) ?? true {
            bodyCache = (a.date, SolarSystem.Body.allCases.map { ($0, SolarSystem.direction(of: $0, date: a.date, latitude: a.lat, longitude: a.lon)) })
        }
        bodies = bodyCache!.dirs.compactMap { body, dir in
            Pointing.tangentOffset(of: dir, rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
                .flatMap { abs($0.x) < 2 && abs($0.y) < 2 ? BodyDot(body: body, x: $0.x, y: $0.y) : nil }   // within ~63° of centre
        }
    }

    private func skyDots() -> [SkyDot] {
        guard let catalog, let a = attitude else { return [] }
        let p = Pointing.j2000Direction(rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
        return catalog.stars(within: skyRadius, of: p.dir).compactMap { star in
            guard star.mag <= skyMagnitudeLimit else { return nil }
            return Pointing.tangentOffset(of: star.direction, rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
                .map { SkyDot(star: star, x: $0.x, y: $0.y, hasSystem: map.system(for: star) != nil) }
        }
    }

    /// Plain-text stats for the debug sheet: catalog-wide match rate, breakdowns, and what's in view right now.
    public func debugReport() -> String {
        guard let catalog else { return "Star catalog failed to load." }
        let stats = MapStats(catalog: catalog, map: map)
        let dots = skyDots()
        var extra = ["selected: \(selected?.displayName ?? "none") · system: \(system?.name ?? "none") · locked: \(isLocked)"]
        if let a = aim { extra.append(String(format: "aim: alt %.1f° az %.1f° RA %.2fh Dec %.1f°", a.alt, a.az, a.ra / 15, a.dec)) }
        if let g = guide { extra.append(String(format: "guide: %@ · %.0f° away · bearing %.0f°", g.target.name, g.separation, g.bearing)) }
        return stats.report(mapGenerated: mapGenerated, inView: dots.isEmpty ? nil : (dots.count, dots.filter(\.hasSystem).count), extra: extra)
    }

    private func refreshGuide() {
        guard let t = guideTarget, let a = attitude else { guide = nil; return }
        let v = Pointing.cameraVector(of: t.direction, rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
        guide = GuideState(target: t, camera: v)
    }

    /// Point the guide arrows at an Elite system. Offline for the few hundred systems in the bundled map;
    /// otherwise one EDSM request, made only because you asked.
    public func startGuiding(toSystem rawName: String) async {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guideToken += 1; let token = guideToken
        guideStatus = .searching
        var ref = map.system(named: name)
        if ref == nil {
            do { ref = try await client.systems(named: [name]).first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
            catch {
                guard token == guideToken else { return }
                guideStatus = .failed(error.localizedDescription); return
            }
        }
        guard token == guideToken else { return }
        guard let ref else { guideStatus = .failed("No system called “\(name)” with known coordinates."); return }
        guard let target = GuideTarget(name: ref.name, position: ref.position) else { guideStatus = .failed("That's Sol, you're standing in it."); return }
        guideTarget = target; guideStatus = .active
        refreshGuide()
    }

    public func stopGuiding() {
        guideToken += 1
        guideTarget = nil; guide = nil; guideStatus = .idle
    }

    private func refreshMarkers() {
        guard let a = attitude else { markers = []; lockBearing = nil; return }
        // Locked means focused on one star: its neighbours lose their rings.
        var stars = isLocked ? [] : candidates.map(\.star)
        if let s = selected, !stars.contains(where: { $0.id == s.id }) { stars.append(s) }
        markers = stars.compactMap { star in
            Pointing.tangentOffset(of: star.direction, rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
                .map { Marker(star: star, x: $0.x, y: $0.y, isSelected: star.id == selected?.id) }
        }
        lockBearing = isLocked ? selected.map { s in
            let v = Pointing.cameraVector(of: s.direction, rotation: a.rotation, latitude: a.lat, longitude: a.lon, date: a.date)
            return atan2(v.x, v.y) * 180 / .pi
        } : nil
    }

    /// Choose a star. Offline; shows cached details if we already have fresh ones.
    public func select(_ star: Star) {
        task?.cancel()
        selected = star
        system = map.system(for: star)
        if let s = system, let cached = store.load(s.name) { details = .loaded(cached, cached: true) } else { details = .notRequested }
        refreshMarkers()
    }

    /// The only path to the network: fetch details (or, with no mapped system, do a live name search).
    public func requestDetails() {
        guard let star = selected else { return }
        if case .loading = details { return }
        isLocked = true      // keep the star in focus while we fetch; tap to release
        details = .loading
        task?.cancel()
        task = Task { [client, store] in
            do {
                let info: SystemInfo
                if let s = system { info = try await client.details(name: s.name, id64: s.id64) }
                else {
                    guard case .found(let i) = try await client.lookup(star) else {
                        if !Task.isCancelled, selected?.id == star.id { details = .notFound }
                        return
                    }
                    info = i
                }
                guard !Task.isCancelled, selected?.id == star.id else { return }
                store.save(info)
                if system == nil, let p = info.position { system = EDSystemRef(name: info.name, id: info.id, id64: info.id64, x: p.x, y: p.y, z: p.z) }
                details = .loaded(info, cached: false)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, selected?.id == star.id else { return }
                details = .failed(error.localizedDescription)
            }
        }
    }

    /// Start a compass calibration: point the phone's top edge at a bright star or planet (sighting along the
    /// edge with your eye, so the camera never needs to see it) and hold still. It finishes on its own.
    public func startCalibration() {
        calibrationSamples = []
        calibrationAim = CalibrationAim(target: nil, progress: 0, edgeAlt: 0, edgeAz: 0, beacons: [])
        if let r = rawAttitude { update(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date) }
    }
    public func cancelCalibration() { calibrationSamples = []; calibrationAim = nil }

    /// Objects bright enough to sight by eye: the Moon, planets and stars of magnitude 1.5 or brighter.
    private func brightObjects() -> [(name: String, mag: Double, direction: Vec3)] {
        // Every star this bright has a proper name; the unnamed ones are duplicate catalog entries.
        let stars = (catalog?.stars ?? []).filter { $0.mag <= 1.5 && $0.proper != nil }
        return stars.map { (name: $0.displayName, mag: $0.mag, direction: $0.direction) }
            + (bodyCache?.dirs ?? []).filter { $0.0 != .sun }.map { (name: $0.0.rawValue, mag: Self.bodyMagnitude[$0.0] ?? 0, direction: $0.1) }
    }
    /// Rough typical brightness, only for sorting and dot size.
    private static let bodyMagnitude: [SolarSystem.Body: Double] = [.moon: -10, .venus: -4, .jupiter: -2.5, .mars: 0, .mercury: 0, .saturn: 0.7]

    private func calibrationSample(raw: [Double], latitude: Double, longitude: Double, date: Date) {
        if bodyCache == nil { bodyCache = (date, SolarSystem.Body.allCases.map { ($0, SolarSystem.direction(of: $0, date: date, latitude: latitude, longitude: longitude)) }) }
        let edge = Vec3(raw[3], raw[4], raw[5])   // the device's +Y (top edge) in north/west/up
        calibrationSamples.append((date, edge))
        calibrationSamples.removeAll { date.timeIntervalSince($0.date) > calibrationHold + 0.5 }
        // The steady run: samples, newest first, that stay within `calibrationSteadiness` of the newest one.
        let run = calibrationSamples.reversed().prefix { $0.edge.angle(to: edge) < calibrationSteadiness }
        let held = run.last.map { date.timeIntervalSince($0.date) } ?? 0
        // Pick the target with the current correction, so an already-calibrated compass picks better.
        let corrected = Calibration.multiply(raw, Calibration.heading(headingCorrection))
        let edgeNow = Self.altAz(Vec3(corrected[3], corrected[4], corrected[5]))
        let edgeDir = Self.j2000(edgeOf: corrected, latitude: latitude, longitude: longitude, date: date)
        let jdNow = Astro.julianDate(date), lstNow = Astro.lst(date: date, longitude: longitude)
        let objects = brightObjects()
        let beacons = objects.compactMap { o -> SkyBeacon? in
            let eq = Astro.raDec(of: Astro.precessFromJ2000(o.direction, jd: jdNow))
            let h = Astro.equatorialToHorizontal(ra: eq.ra, dec: eq.dec, lat: latitude, lst: lstNow)
            return h.alt > 5 ? SkyBeacon(name: o.name, mag: o.mag, alt: h.alt, az: h.az) : nil
        }.sorted { $0.mag < $1.mag }
        let eligible = Set(beacons.filter { $0.alt <= Calibration.maxTargetAltitude }.map(\.name))
        let target = objects.filter { $0.direction.angle(to: edgeDir) < Calibration.searchRadius && eligible.contains($0.name) }
            .min { $0.direction.angle(to: edgeDir) < $1.direction.angle(to: edgeDir) }
        guard held >= calibrationHold, let target else {
            calibrationAim = CalibrationAim(target: target?.name, progress: target == nil ? 0 : min(held / calibrationHold, 0.99),
                                            edgeAlt: edgeNow.alt, edgeAz: edgeNow.az, beacons: beacons)
            return
        }
        var mean = Vec3(0, 0, 0)
        for s in run { mean = Vec3(mean.x + s.edge.x, mean.y + s.edge.y, mean.z + s.edge.z) }
        let measured = Self.altAz(mean)
        let jd = Astro.julianDate(date)
        let eq = Astro.raDec(of: Astro.precessFromJ2000(target.direction, jd: jd))
        let truth = Astro.equatorialToHorizontal(ra: eq.ra, dec: eq.dec, lat: latitude, lst: Astro.lst(date: date, longitude: longitude))
        var d = (measured.az - truth.az).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        let tilt = measured.alt - truth.alt
        calibrationSamples = []
        guard abs(tilt) <= Calibration.maxTiltMiss else {
            // Keep calibrating so you can simply try again.
            calibrationNote = String(format: "Not saved: the edge was %.1f° %@ %@, so the sighting missed. Hold it again.",
                                     abs(tilt), tilt > 0 ? "above" : "below", target.name)
            calibrationAim = CalibrationAim(target: target.name, progress: 0, edgeAlt: edgeNow.alt, edgeAz: edgeNow.az, beacons: beacons)
            return
        }
        headingCorrection = d
        calibrationAim = nil
        calibrationNote = String(format: "Calibrated on %@: compass was %.1f° %@ of true · tilt within %.1f°", target.name, abs(d), d >= 0 ? "east" : "west", abs(tilt))
        if let r = rawAttitude { update(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date) }
    }

    /// A frozen moment for snapshot calibration: the sensor attitude before any correction, and where the stars
    /// should appear in the picture by that attitude.
    public struct Snapshot {
        public struct Mark {
            public let name: String
            public let mag: Double
            public let isBody: Bool
            /// Tangent-plane offset from the picture centre in focal lengths: +x right, +y up.
            public let x: Double, y: Double
        }
        public let rotation: [Double]
        public let latitude: Double, longitude: Double
        public let date: Date
        public let marks: [Mark]
    }

    /// Freeze the current sensor reading for snapshot calibration (take the camera frame at the same moment).
    public func takeSnapshot(magnitudeLimit: Double = 4.5) -> Snapshot? {
        guard let catalog, let r = rawAttitude else { return nil }
        func offset(_ dir: Vec3) -> (x: Double, y: Double)? {
            Pointing.tangentOffset(of: dir, rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date)
                .flatMap { abs($0.x) < 1.5 && abs($0.y) < 1.5 ? $0 : nil }
        }
        let p = Pointing.j2000Direction(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date)
        var marks = catalog.stars(within: skyRadius, of: p.dir).filter { $0.mag <= magnitudeLimit }.compactMap { s in
            offset(s.direction).map { Snapshot.Mark(name: s.displayName, mag: s.mag, isBody: false, x: $0.x, y: $0.y) }
        }
        for b in SolarSystem.Body.allCases where b != .sun {
            if let o = offset(SolarSystem.direction(of: b, date: r.date, latitude: r.lat, longitude: r.lon)) {
                marks.append(Snapshot.Mark(name: b.rawValue, mag: -3, isBody: true, x: o.x, y: o.y))
            }
        }
        return Snapshot(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date, marks: marks)
    }

    /// Save the compass correction a snapshot alignment shows. `center` is the point of the predicted star chart
    /// (focal lengths, +x right, +y up) that the alignment carried onto the real picture's centre.
    @discardableResult
    public func calibrate(from snapshot: Snapshot, center: (x: Double, y: Double)) -> (compass: Double, tilt: Double) {
        let e = Calibration.headingError(rotation: snapshot.rotation, centerOffset: center)
        headingCorrection = e.compass
        calibrationNote = String(format: "Calibrated from snapshot: compass was %.1f° %@ of true · tilt %.1f° %@", abs(e.compass),
                                 e.compass >= 0 ? "east" : "west", abs(e.tilt), e.tilt >= 0 ? "high" : "low")
        if let r = rawAttitude { update(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date) }
        return e
    }

    /// Restore a saved correction (0 clears it).
    public func setHeadingCorrection(_ degrees: Double) {
        headingCorrection = degrees
        calibrationNote = degrees == 0 ? "Calibration reset" : String(format: "Using saved compass correction %.1f°", degrees)
        if let r = rawAttitude { update(rotation: r.rotation, latitude: r.lat, longitude: r.lon, date: r.date) }
    }

    private static func altAz(_ v: Vec3) -> (alt: Double, az: Double) {
        let n = v.dot(v).squareRoot()
        return (asin(max(-1, min(1, v.z / n))) * 180 / .pi, wrap360(atan2(-v.y, v.x) * 180 / .pi))
    }

    private static func j2000(edgeOf m: [Double], latitude: Double, longitude: Double, date: Date) -> Vec3 {
        let h = altAz(Vec3(m[3], m[4], m[5]))
        let eq = Astro.horizontalToEquatorial(alt: h.alt, az: h.az, lat: latitude, lst: Astro.lst(date: date, longitude: longitude))
        return Astro.precessToJ2000(Astro.unit(raDeg: eq.ra, decDeg: eq.dec), jd: Astro.julianDate(date))
    }

    /// Freeze the current target so you can lower the phone and read/tap through to Inara.
    public func toggleLock() { isLocked.toggle() }
}
