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

    /// Freeze the current target so you can lower the phone and read/tap through to Inara.
    public func toggleLock() { isLocked.toggle() }
}
