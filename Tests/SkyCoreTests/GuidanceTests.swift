import Testing
import Foundation
@testable import SkyCore

@Suite struct GuidanceTests {
    static let catalog = try! StarCatalog.loadBundled()
    static let sirius = catalog.stars.first { $0.proper == "Sirius" }!
    static let lat = 34.05, lon = -118.25

    @Test func edPositionRoundTripsToTheSkyDirection() {
        for s in Self.catalog.stars.prefix(200) {
            guard let p = s.edPosition, let d = EDCoordinates.direction(to: p) else { continue }
            eq(d.angle(to: s.direction), 0, accuracy: 0.01)
        }
        isNil(EDCoordinates.direction(to: EDPosition(x: 0, y: 0, z: 0)))
    }

    @Test func guideStateSaysWhichWayToTurn() {
        let (rot, when) = EDSMAndTrackerTests.aim(at: Self.sirius, lat: Self.lat, lon: Self.lon)
        let target = GuideTarget(name: "Sirius", position: Self.sirius.edPosition!)!
        func state(_ r: [Double]) -> GuideState {
            GuideState(target: target, camera: Pointing.cameraVector(of: target.direction, rotation: r, latitude: Self.lat, longitude: Self.lon, date: when))
        }
        let on = state(rot)
        eq(on.separation, 0, accuracy: 0.05); isTrue(on.isOnTarget(within: 3)); notNil(on.offset)

        // Aim well above the star: the target must be straight down on screen.
        let h = Pointing.boresightAltAz(rotation: rot)
        let below = state(TestSupport.rotation(alt: min(h.alt + 20, 89), az: h.az))
        isTrue(abs(abs(below.bearing) - 180) < 5, "bearing \(below.bearing)")
        isTrue(below.separation > 15)

        // Looking the other way entirely: behind the camera, no on-screen offset, but still a bearing.
        let behind = state(TestSupport.rotation(alt: 20, az: h.az + 180))
        isTrue(behind.separation > 90); isNil(behind.offset)
    }

    @Test @MainActor func guidingUsesTheOfflineMapWithoutNetwork() async {
        let calls = EDSMAndTrackerTests.Counter()
        let ref = EDSystemRef(name: "Sirius", id: 1, x: 6.25, y: -1.28125, z: -5.75)
        let t = TargetTracker(catalog: Self.catalog, map: EDSystemMap(generated: "t", systems: ["1": ref]),
                              client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]", calls: calls), limiter: nil), store: MemoryDetailsStore())
        let (rot, when) = EDSMAndTrackerTests.aim(at: Self.sirius, lat: Self.lat, lon: Self.lon)
        t.update(rotation: rot, latitude: Self.lat, longitude: Self.lon, date: when)
        await t.startGuiding(toSystem: "  sirius ")
        eq(t.guideStatus, .active); eq(calls.n, 0)
        eq(t.guide!.separation, 0, accuracy: 1)   // EDSM coords are rounded to 1/32 ly: ~0.3° at Sirius
        t.stopGuiding()
        eq(t.guideStatus, .idle); isNil(t.guide)
    }

    @Test @MainActor func guidingFallsBackToOneEDSMRequestAndReportsUnknownNames() async {
        let calls = EDSMAndTrackerTests.Counter()
        let hit = #"[{"name":"Colonia","coords":{"x":-9530.5,"y":-910.28,"z":19808.1}}]"#
        let t = TargetTracker(catalog: Self.catalog, map: .empty,
                              client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: hit, calls: calls), limiter: nil), store: MemoryDetailsStore())
        await t.startGuiding(toSystem: "Colonia")
        eq(t.guideStatus, .active); eq(calls.n, 1); eq(t.guideTarget?.name, "Colonia")
        let none = TargetTracker(catalog: Self.catalog, map: .empty,
                                 client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        await none.startGuiding(toSystem: "Nowhere Special")
        guard case .failed = none.guideStatus else { return fail("expected failure, got \(none.guideStatus)") }
        isNil(none.guideTarget)
    }

    @Test @MainActor func requestingDetailsLocksTheTarget() {
        let t = TargetTracker(catalog: Self.catalog, map: .empty, client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        let (rot, when) = EDSMAndTrackerTests.aim(at: Self.sirius, lat: Self.lat, lon: Self.lon)
        t.update(rotation: rot, latitude: Self.lat, longitude: Self.lon, date: when)
        isTrue(!t.isLocked)
        t.requestDetails()
        isTrue(t.isLocked)
        t.update(rotation: TestSupport.rotation(alt: 80, az: 10), latitude: Self.lat, longitude: Self.lon, date: when)
        eq(t.selected?.proper, "Sirius")
    }

    @Test @MainActor func reticleMarksOnlyDrawnStarsAndOnlyTheLockedOne() {
        let t = TargetTracker(catalog: Self.catalog, map: .empty, client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        let alcyone = Self.catalog.stars.first { $0.proper == "Alcyone" }!   // the Pleiades: many faint stars in the reticle
        let (rot, when) = EDSMAndTrackerTests.aim(at: alcyone, lat: Self.lat, lon: Self.lon)
        t.skyMagnitudeLimit = 6.5
        t.update(rotation: rot, latitude: Self.lat, longitude: Self.lon, date: when)
        let all = t.markers.count
        t.skyMagnitudeLimit = 4
        t.update(rotation: rot, latitude: Self.lat, longitude: Self.lon, date: when)
        isTrue(t.markers.count < all, "\(t.markers.count) of \(all)")
        isTrue(t.markers.allSatisfy { $0.star.mag <= 4 } && t.candidates.allSatisfy { $0.star.mag <= 4 })
        isTrue(t.markers.count > 1, "need neighbours for the lock check")
        t.toggleLock()
        eq(t.markers.map(\.star.id), [t.selected!.id])
        t.toggleLock()
        isTrue(t.markers.count > 1)
    }

    @Test @MainActor func holdingTheTopEdgeOnABrightStarCalibratesTheCompass() throws {
        let t = TargetTracker(catalog: Self.catalog, map: .empty, client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        func star(_ n: String) -> Star { Self.catalog.stars.first { $0.proper == n }! }
        func altAz(_ s: Star, _ when: Date) -> (alt: Double, az: Double) {
            let eq = Astro.raDec(of: Astro.precessFromJ2000(s.direction, jd: Astro.julianDate(when)))
            return Astro.equatorialToHorizontal(ra: eq.ra, dec: eq.dec, lat: Self.lat, lst: Astro.lst(date: when, longitude: Self.lon))
        }
        // A compass reading 2° east of true: what the sensors report for a phone truly in attitude `m`.
        func sensed(_ m: [Double]) -> [Double] { Calibration.multiply(m, Calibration.heading(-2)) }

        let capella = star("Capella")
        // An hour when Capella is low enough to calibrate on, and one when it's too high.
        let base = Date(timeIntervalSince1970: 1_796_000_000)
        let hours = (0..<24).map { base.addingTimeInterval(Double($0) * 3600) }
        let when = try unwrap(hours.first { (20...40).contains(altAz(capella, $0).alt) })
        let high = try unwrap(hours.first { altAz(capella, $0).alt > 60 })
        let h = altAz(capella, when)
        // Top edge on Capella means the camera looks 90° below it.
        let edgeOnCapella = sensed(Pointing.rotation(alt: h.alt - 90, az: h.az))
        var clock = when
        func feed(_ m: [Double], _ seconds: Double) {
            for _ in 0..<Int(seconds * 30) { clock += 1.0 / 30; t.update(rotation: m, latitude: Self.lat, longitude: Self.lon, date: clock) }
        }

        t.startCalibration()
        // A shaky hand never completes: alternate between two attitudes 1° apart.
        let shaky = sensed(Pointing.rotation(alt: h.alt - 90, az: h.az + 1))
        for i in 0..<90 { feed(i % 2 == 0 ? edgeOnCapella : shaky, 1.0 / 30) }
        eq(t.headingCorrection, 0)
        feed(edgeOnCapella, 1.0)
        eq(t.calibrationAim?.target, "Capella")
        // The guide shows where the edge points and where Capella is: same altitude (tilt is trusted), azimuth
        // 2° apart (the compass error being measured).
        let aim = try unwrap(t.calibrationAim), beacon = try unwrap(aim.beacons.first { $0.name == "Capella" })
        eq(aim.edgeAlt, h.alt, accuracy: 0.01); eq(beacon.alt, h.alt, accuracy: 0.05)
        eq((aim.edgeAz - beacon.az + 540).truncatingRemainder(dividingBy: 360) - 180, 2, accuracy: 0.05)
        isTrue(aim.beacons.allSatisfy { $0.alt > 5 }); isTrue(aim.beacons.first!.mag <= aim.beacons.last!.mag)
        isTrue((t.calibrationAim?.progress ?? 0) > 0.5, "progress \(t.calibrationAim?.progress ?? -1)")
        feed(edgeOnCapella, 1.0)
        isNil(t.calibrationAim)
        eq(t.headingCorrection, 2, accuracy: 0.01)
        let calibrated = t.headingCorrection

        // A sighting 3° above the star is a miss: nothing is saved and calibration carries on.
        t.startCalibration()
        feed(sensed(Pointing.rotation(alt: h.alt + 3 - 90, az: h.az)), 2.0)
        eq(t.headingCorrection, calibrated); notNil(t.calibrationAim)
        isTrue(t.calibrationNote?.hasPrefix("Not saved") == true, t.calibrationNote ?? "no note")
        // High up, a small sideways miss becomes a big azimuth error, so a star 60°+ up is never a target.
        clock = high
        let hh = altAz(capella, high)
        feed(sensed(Pointing.rotation(alt: hh.alt - 90, az: hh.az)), 2.0)
        isTrue(t.calibrationAim?.target != "Capella"); eq(t.headingCorrection, calibrated)
        t.cancelCalibration()

        // The camera, aimed at a star elsewhere in the sky at another time, now lands on it.
        let betelgeuse = star("Betelgeuse")
        let (rot, later) = EDSMAndTrackerTests.aim(at: betelgeuse, lat: Self.lat, lon: Self.lon)
        t.update(rotation: sensed(rot), latitude: Self.lat, longitude: Self.lon, date: later)
        let m = try unwrap(t.markers.first { $0.star.id == betelgeuse.id })
        eq(m.x, 0, accuracy: 1e-4); eq(m.y, 0, accuracy: 1e-4)

        t.setHeadingCorrection(0)
        let off = try unwrap(t.markers.first { $0.star.id == betelgeuse.id })
        isTrue(abs(atan(off.x) * 180 / .pi) > 0.5, "uncorrected compass should push the star sideways")
    }

    @Test @MainActor func aligningASnapshotOnItsStarsCalibratesTheCompass() throws {
        let t = TargetTracker(catalog: Self.catalog, map: .empty, client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        func star(_ n: String) -> Star { Self.catalog.stars.first { $0.proper == n }! }
        // A compass reading 5° east of true; the camera really points 10° to the right of Castor and 4° below it.
        func sensed(_ m: [Double]) -> [Double] { Calibration.multiply(m, Calibration.heading(-5)) }
        let castor = star("Castor"), pollux = star("Pollux")
        let (aimed, when) = EDSMAndTrackerTests.aim(at: castor, lat: Self.lat, lon: Self.lon)
        let h = Pointing.boresightAltAz(rotation: aimed)
        let truth = Pointing.rotation(alt: h.alt - 4, az: h.az + 10)
        t.update(rotation: sensed(truth), latitude: Self.lat, longitude: Self.lon, date: when)
        let snap = try unwrap(t.takeSnapshot())
        func predicted(_ s: Star) throws -> (x: Double, y: Double) { let m = try unwrap(snap.marks.first { $0.name == s.displayName }); return (m.x, m.y) }
        func seen(_ s: Star) throws -> (x: Double, y: Double) {
            try unwrap(Pointing.tangentOffset(of: s.direction, rotation: truth, latitude: Self.lat, longitude: Self.lon, date: when))
        }
        // Slide and turn the predicted rings so Castor and Pollux sit on the real stars, as a hand would:
        // seen = R(turn) · predicted + shift, so the picture's centre was predicted at −R(−turn) · shift.
        let (pc, pp, sc, sp) = (try predicted(castor), try predicted(pollux), try seen(castor), try seen(pollux))
        let turn = atan2(sp.y - sc.y, sp.x - sc.x) - atan2(pp.y - pc.y, pp.x - pc.x)
        let mid = ((pc.x + pp.x) / 2, (pc.y + pp.y) / 2), seenMid = ((sc.x + sp.x) / 2, (sc.y + sp.y) / 2)
        let shift = (seenMid.0 - (mid.0 * cos(turn) - mid.1 * sin(turn)), seenMid.1 - (mid.0 * sin(turn) + mid.1 * cos(turn)))
        isTrue(hypot(shift.0, shift.1) > 0.05, "the rings start visibly off")
        let center = (-(shift.0 * cos(-turn) - shift.1 * sin(-turn)), -(shift.0 * sin(-turn) + shift.1 * cos(-turn)))
        let e = t.calibrate(from: snap, center: center)
        eq(e.compass, 5, accuracy: 0.15); eq(e.tilt, 0, accuracy: 0.15)
        eq(t.headingCorrection, e.compass)
        // The live overlay now puts Pollux where the camera really sees it.
        let m = try unwrap(t.markers.first { $0.star.id == pollux.id } ?? t.sky.first { $0.star.id == pollux.id }.map { TargetTracker.Marker(star: $0.star, x: $0.x, y: $0.y, isSelected: false) })
        eq(m.x, sp.x, accuracy: 0.004); eq(m.y, sp.y, accuracy: 0.004)
    }

    @Test @MainActor func skyOverlayShowsNakedEyeStarsByDefaultWithAimedStarAtCentre() {
        let ref = EDSystemRef(name: "Sirius", id: 1, x: 6.25, y: -1.28125, z: -5.75)
        let t = TargetTracker(catalog: Self.catalog, map: EDSystemMap(generated: "t", systems: [String(Self.sirius.id): ref]),
                              client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        let (rot, when) = EDSMAndTrackerTests.aim(at: Self.sirius, lat: Self.lat, lon: Self.lon)
        t.update(rotation: rot, latitude: Self.lat, longitude: Self.lon, date: when)
        isTrue(t.sky.count > 20, "only \(t.sky.count) stars")
        // The cone holds hundreds of fainter catalog stars; none of them may be drawn.
        isTrue(Self.catalog.stars(within: t.skyRadius, of: Self.sirius.direction).count > 2 * t.sky.count)
        isTrue(t.sky.allSatisfy { $0.star.mag <= 4 })
        let s = t.sky.first { $0.star.id == Self.sirius.id }!
        eq(s.x, 0, accuracy: 0.01); eq(s.y, 0, accuracy: 0.01); isTrue(s.hasSystem)
        isTrue(t.sky.contains { !$0.hasSystem })
        // Raising the limit redraws at once, without waiting for the next motion sample.
        let bright = t.sky.count
        t.skyMagnitudeLimit = 6.5
        isTrue(t.sky.count > 2 * bright, "\(t.sky.count) vs \(bright)")
        t.showSky = false
        isTrue(t.sky.isEmpty)
    }
}

@Suite struct MapStatsTests {
    @Test func statsMatchTheBundledMapAndReportIsReadable() throws {
        let catalog = try StarCatalog.loadBundled(), map = EDSystemMap.loadBundled()
        let s = MapStats(catalog: catalog, map: map)
        eq(s.total, catalog.stars.count); eq(s.matched, map.systems.count)
        eq(s.unmatched.count, s.total - s.matched)
        for rows in [s.byMagnitude, s.byDistance, s.byNameKind] { eq(rows.reduce(0) { $0 + $1.total }, s.total) }
        let r = s.report(mapGenerated: map.generated, inView: (10, 7))
        isTrue(r.contains("UNMATCHED"), r); isTrue(r.contains("3 unmatched (30.0%)"), r)
    }
}

@Suite struct MatchingTests {
    static let catalog = try! StarCatalog.loadBundled()
    func star(_ n: String) -> Star { Self.catalog.stars.first { $0.displayName == n || $0.proper == n }! }
    func hit(_ name: String, _ id: Int, _ off: Double?, angle: Double? = nil, dr: Double? = nil, at p: EDPosition = EDPosition(x: 0, y: 0, z: 0)) -> EDSystemMap.DumpHit {
        .init(name: name, id: id, id64: nil, x: p.x, y: p.y, z: p.z, offset: off, angle: angle ?? (off == nil ? nil : 0.01), dr: dr ?? (off == nil ? nil : 0))
    }

    @Test func candidateNamesIncludeEDStyleFlamsteedBayerAndSpellings() {
        let zeta = Self.catalog.stars.first { $0.bayer == "Zet" && $0.constellation == "Per" }!
        isTrue(SystemNames.candidates(for: zeta).contains("44 Zeta Persei"))
        let omega = Self.catalog.stars.first { $0.bayer == "Ome-2" && $0.constellation == "Sco" }!
        isTrue(SystemNames.candidates(for: omega).contains("10 Omega-2 Scorpii"), "\(SystemNames.candidates(for: omega))")
        let cra = Self.catalog.stars.first { $0.bayer == "Mu" && $0.constellation == "CrA" }!
        isTrue(SystemNames.candidates(for: cra).contains("Mu Coronae Austrinae"))
    }

    @Test func numberedNamesThatDisagreeWithTheStarAreRejected() {
        let s = Self.catalog.stars.first { $0.hip != nil && $0.hd != nil }!
        isTrue(EDSystemMap.contradicts(edName: "HIP \(s.hip! + 1)", star: s))
        isTrue(!EDSystemMap.contradicts(edName: "HIP \(s.hip!)", star: s))
        isTrue(EDSystemMap.contradicts(edName: "HD \(s.hd! + 7)", star: s))
        isTrue(!EDSystemMap.contradicts(edName: "Achenar", star: s))
        isTrue(!EDSystemMap.contradicts(edName: "HIP 12345 A", star: s))     // not a plain number: leave to the other checks
    }

    @Test func positionMatchIsDirectionFirstAndNeedsToBeClearlyTheNearest() {
        // Right direction, ED distance 28 ly shorter than HYG's (like Sargas): still accepted.
        eq(EDSystemMap.acceptNearest([hit("Sargas", 1, 5.6, angle: 0.0, dr: -28)], distanceLy: 300)?.name, "Sargas")
        isNil(EDSystemMap.acceptNearest([hit("A", 1, 2, angle: 0.3, dr: 0)], distanceLy: 300))                       // wrong direction
        isNil(EDSystemMap.acceptNearest([hit("A", 1, 20, angle: 0.0, dr: 120)], distanceLy: 300))                    // distance not even close
        isNil(EDSystemMap.acceptNearest([hit("A", 1, 60, angle: 0.0, dr: 200)], distanceLy: 1500))                   // gap over the 150 ly cap
        isNil(EDSystemMap.acceptNearest([hit("A", 1, 0.2), hit("B", 2, 0.5)], distanceLy: 139))                      // runner-up too close
        eq(EDSystemMap.acceptNearest([hit("A", 1, 0.2), hit("B", 2, 5)], distanceLy: 139)?.name, "A")
        isNil(EDSystemMap.acceptNearest([hit("A", 1, 0.1)], distanceLy: nil))                                        // no distance, no position test
    }

    @Test func assemblePrefersNameMatchesAndNeverSharesASystem() {
        let a = Self.catalog.stars[0], b = Self.catalog.stars[1], c = Self.catalog.stars[2]
        let perStar: [(Star, [String])] = [(a, ["Aname"]), (b, ["Bname"]), (c, ["Cname"])]
        let pos = { (s: Star) in s.edPosition ?? EDPosition(x: 0, y: 0, z: 0) }
        var m: [Int: EDSystemMap.StarDumpMatches] = [:]
        m[a.id] = .init(id: a.id, nameHits: [hit("Aname", 10, nil, at: pos(a))], near: [])
        // b and c both want system 10 by position; a already owns it by name, so neither may take it.
        m[b.id] = .init(id: b.id, nameHits: [], near: [hit("Aname", 10, 0.05)])
        m[c.id] = .init(id: c.id, nameHits: [], near: [hit("Other", 11, 0.05)])
        let map = EDSystemMap.assemble(perStar: perStar, matches: m, generated: "t")
        eq(map.system(for: a)?.name, "Aname"); isNil(map.system(for: a)?.via)
        isNil(map.system(for: b))
        // c needs a known distance to be position-matched; only assert the rule when the catalog has one.
        if c.distanceLy != nil, EDSystemMap.acceptNearest(m[c.id]!.near, distanceLy: c.distanceLy) != nil {
            isTrue(["position", "direction"].contains(map.system(for: c)?.via ?? ""))
        }
    }

    @Test func galacticMatrixReproducesEDToWithinItsRounding() throws {
        let map = EDSystemMap.loadBundled()
        var errs: [Double] = []
        for s in Self.catalog.stars {
            guard let r = map.system(for: s), r.via == nil, let p = s.edPosition, p.distanceFromSol > 20 else { continue }
            errs.append(p.distance(to: r.position))
        }
        errs.sort()
        isTrue(errs.count > 3000, "\(errs.count)")
        isTrue(errs[errs.count / 2] < 0.06, "median \(errs[errs.count / 2]) ly")
    }
}
