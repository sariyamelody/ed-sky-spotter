import Testing
import Foundation
@testable import SkyCore

@Suite struct EDSMAndTrackerTests {
    static let catalog = try! StarCatalog.loadBundled()
    var sirius: Star { Self.catalog.stars.first { $0.proper == "Sirius" }! }

    /// Canned EDSM responses keyed on URL path.
    static func stub(batch: String, calls: Counter = Counter()) -> EDSMClient.Fetch {
        { url in
            calls.bump()
            switch url.path {
            case "/api-v1/systems": return Data(batch.utf8)
            case "/api-v1/system": return Data(#"{"name":"Sirius","id":19974,"id64":121569805492,"coords":{"x":6.25,"y":-1.28125,"z":-5.75},"requirePermit":true,"permitName":"Sirius","information":{"allegiance":"Independent","government":"Corporate","faction":"Sirius Corporation","factionState":"Expansion","population":2501068,"security":"High","economy":"Industrial","secondEconomy":"Extraction"},"primaryStar":{"type":"A (Blue-White) Star","name":"Sirius","isScoopable":true}}"#.utf8)
            case "/api-system-v1/stations": return Data(#"{"name":"Sirius","stations":[{"name":"Patterson Enterprise","type":"Coriolis Starport","distanceToArrival":500}]}"#.utf8)
            case "/api-system-v1/bodies": return Data(#"{"name":"Sirius","bodyCount":4,"bodies":[]}"#.utf8)
            case "/api/system/121569805492": return Data(#"{"record":{"name":"Sirius","controlling_power":"Zemina Torval","power":["Zemina Torval","Aisling Duval"],"power_state":"Fortified","power_state_control_progress":0.61,"power_state_reinforcement":1200,"power_state_undermining":300,"updated_at":"2026-12-02T10:00:00Z"}}"#.utf8)
            default: throw URLError(.badURL)
            }
        }
    }
    final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var _n = 0
        var n: Int { get { lock.lock(); defer { lock.unlock() }; return _n } set { lock.lock(); _n = newValue; lock.unlock() } }
        func bump() { lock.lock(); _n += 1; lock.unlock() }
    }

    @Test func testLookupFoundDecodesEverything() async throws {
        let c = EDSMClient(fetch: Self.stub(batch: #"[{"name":"Sirius","coords":{"x":6.25,"y":-1.28125,"z":-5.75}}]"#))
        guard case .found(let i) = try await c.lookup(sirius) else { return fail("not found") }
        eq(i.name, "Sirius"); isTrue(i.requiresPermit); eq(i.permitName, "Sirius")
        eq(i.info?.economy, "Industrial"); eq(i.info?.population, 2501068)
        eq(i.primaryStarScoopable, true); eq(i.stations?.count, 1); eq(i.bodyCount, 4); eq(i.powerplay?.undermining, 300)
        eq(i.inaraURL.absoluteString, "https://inara.cz/elite/starsystem/?search=Sirius")
    }

    @Test func testNameHitInTheWrongPlaceIsRejected() async throws {
        let c = EDSMClient(fetch: Self.stub(batch: #"[{"name":"Sirius","coords":{"x":500,"y":0,"z":0}}]"#))
        guard case .notInGame(let tried, let pos) = try await c.lookup(sirius) else { return fail("should be rejected") }
        isTrue(tried.contains("Sirius")); notNil(pos)
    }

    @Test func testNothingFound() async throws {
        let c = EDSMClient(fetch: Self.stub(batch: "[]"))
        guard case .notInGame = try await c.lookup(sirius) else { return fail() }
    }

    @Test func testInformationArrayForUnpopulatedSystemDecodes() throws {
        let json = #"{"name":"HIP 1","id64":1,"coords":{"x":1,"y":2,"z":3},"requirePermit":false,"information":[],"primaryStar":{"type":"K Star","isScoopable":true}}"#
        let r = try JSONDecoder().decode(EDSMClient.SystemResponse.self, from: Data(json.utf8))
        isNil(r.information); eq(r.primaryStar?.type, "K Star")
    }

    // MARK: Tracker: aiming is offline, details are manual + cached

    static let siriusRef = EDSystemRef(name: "Sirius", id: 19974, id64: 121569805492, x: 6.25, y: -1.28125, z: -5.75)

    /// Finds a moment and attitude where `star` is in the reticle for the given observer.
    static func aim(at star: Star, lat: Double, lon: Double) -> (rotation: [Double], date: Date) {
        let base = Date(timeIntervalSince1970: 1_796_000_000)
        let ofDate = Astro.raDec(of: Astro.precessFromJ2000(star.direction, jd: Astro.julianDate(base)))
        for k in 0..<24 {
            let d = base.addingTimeInterval(Double(k) * 3600)
            let h = Astro.equatorialToHorizontal(ra: ofDate.ra, dec: ofDate.dec, lat: lat, lst: Astro.lst(date: d, longitude: lon))
            if h.alt > 20 { return (TestSupport.rotation(alt: h.alt, az: h.az), d) }
        }
        fatalError("star never rises")
    }

    /// Waits (up to 5 s) for an in-flight details request to finish.
    @MainActor func settle(_ t: TargetTracker) async {
        for _ in 0..<500 {
            try? await Task.sleep(for: .milliseconds(10))
            if t.details != .loading && t.details != .notRequested { return }
        }
    }

    @MainActor func makeTracker(calls: Counter, store: DetailsStore = MemoryDetailsStore()) -> TargetTracker {
        TargetTracker(catalog: Self.catalog, map: EDSystemMap(generated: "t", systems: [String(sirius.id): Self.siriusRef]),
                      client: EDSMClient(fetch: Self.stub(batch: "[]", calls: calls), limiter: nil), store: store)
    }

    @Test @MainActor func aimingNeverTouchesTheNetworkAndShowsMappedSystem() {
        let calls = Counter()
        let tracker = makeTracker(calls: calls)
        let (rot, when) = Self.aim(at: sirius, lat: 34.05, lon: -118.25)
        for _ in 0..<500 { tracker.update(rotation: rot, latitude: 34.05, longitude: -118.25, date: when) }
        eq(tracker.selected?.proper, "Sirius")
        eq(tracker.system?.name, "Sirius")
        eq(tracker.details, .notRequested)
        eq(calls.n, 0)
        eq(tracker.aim!.ra, sirius.raDeg, accuracy: 0.01)
    }

    @Test @MainActor func detailsAreFetchedOnlyOnRequestThenCached() async throws {
        let calls = Counter()
        let store = MemoryDetailsStore()
        let tracker = makeTracker(calls: calls, store: store)
        tracker.select(sirius)
        tracker.requestDetails()
        await settle(tracker)
        guard case .loaded(let info, let cached) = tracker.details else { return fail("details: \(tracker.details)") }
        eq(info.name, "Sirius"); isTrue(!cached); eq(calls.n, 4)   // system + stations + bodies + powerplay
        eq(info.powerplay?.state, "Fortified"); eq(info.powerplay?.controllingPower, "Zemina Torval")
        let again = makeTracker(calls: calls, store: store)
        again.select(sirius)
        guard case .loaded(_, let c2) = again.details else { return fail("not cached") }
        isTrue(c2); eq(calls.n, 4)
    }

    @Test @MainActor func lockFreezesTarget() {
        let tracker = makeTracker(calls: Counter())
        let (rot, when) = Self.aim(at: sirius, lat: 34.05, lon: -118.25)
        tracker.update(rotation: rot, latitude: 34.05, longitude: -118.25, date: when)
        tracker.toggleLock()
        tracker.update(rotation: TestSupport.rotation(alt: 80, az: 10), latitude: 34.05, longitude: -118.25, date: when)
        eq(tracker.selected?.proper, "Sirius")
    }

    @Test @MainActor func unmappedStarOffersLiveCheckThatCanFindNothing() async throws {
        let tracker = TargetTracker(catalog: Self.catalog, map: .empty, client: EDSMClient(fetch: Self.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        tracker.select(sirius)
        isNil(tracker.system)
        tracker.requestDetails()
        await settle(tracker)
        eq(tracker.details, .notFound)
    }

    @Test func limiterCapsRequestsAndRecovers() throws {
        final class Clock: @unchecked Sendable { var t = Date(timeIntervalSince1970: 0) }
        let clock = Clock()
        let l = RequestLimiter(maxPerHour: 3, now: { clock.t })
        for _ in 0..<3 { try l.acquire() }
        do { try l.acquire(); fail("should be capped") } catch is EDSMError {}
        clock.t = clock.t.addingTimeInterval(3601)
        try l.acquire()
        l.backOff(seconds: 600)
        do { try l.acquire(); fail("should be backing off") } catch is EDSMError {}
    }
}
