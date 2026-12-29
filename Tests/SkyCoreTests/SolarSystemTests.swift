import Testing
import Foundation
@testable import SkyCore

@Suite struct SolarSystemTests {
    /// Astrometric J2000 RA/Dec from Skyfield with JPL DE421, seen from Ann Arbor (42.28 N, 83.74 W).
    /// The Moon is topocentric; its geocentric position differs by up to ~1°, so a missing parallax fails here.
    static let reference: [(String, [(SolarSystem.Body, Double, Double)])] = [
        ("2026-12-30T02:00:00Z", [(.sun, 278.701, -23.195), (.mercury, 277.125, -24.862), (.venus, 229.696, -14.808),
                                  (.mars, 162.058, 11.072), (.jupiter, 148.733, 13.661), (.saturn, 8.212, 0.862), (.moon, 178.658, -3.306)]),
        ("2025-03-01T12:00:00Z", [(.sun, 342.285, -7.514), (.mercury, 356.885, -0.984), (.venus, 6.933, 10.391),
                                  (.mars, 108.744, 25.876), (.jupiter, 70.515, 21.829), (.saturn, 351.937, -5.559), (.moon, 1.466, 0.041)]),
        ("2030-07-15T06:30:00Z", [(.sun, 114.215, 21.571), (.mercury, 136.191, 18.126), (.venus, 86.583, 22.648),
                                  (.mars, 99.560, 23.889), (.jupiter, 225.154, -16.058), (.saturn, 63.164, 19.250), (.moon, 296.033, -18.776)]),
    ]

    @Test func positionsMatchJPLEphemeris() throws {
        for (iso, bodies) in Self.reference {
            let date = try unwrap(ISO8601DateFormatter().date(from: iso))
            for (body, ra, dec) in bodies {
                let got = SolarSystem.direction(of: body, date: date, latitude: 42.28, longitude: -83.74)
                let err = got.angle(to: Astro.unit(raDeg: ra, decDeg: dec))
                lt(err, body == .moon ? 0.25 : 0.1, "\(body) at \(iso)")
            }
        }
    }

    @Test @MainActor func overlayIncludesBodiesInViewAndDropsThemWhenOff() throws {
        let t = TargetTracker(catalog: try StarCatalog.loadBundled(), map: .empty,
                              client: EDSMClient(fetch: EDSMAndTrackerTests.stub(batch: "[]"), limiter: nil), store: MemoryDetailsStore())
        let when = try unwrap(ISO8601DateFormatter().date(from: "2026-12-30T02:00:00Z"))
        let jupiter = SolarSystem.direction(of: .jupiter, date: when, latitude: 42.28, longitude: -83.74)
        let lst = Astro.lst(date: when, longitude: -83.74)
        let radec = Astro.raDec(of: Astro.precessFromJ2000(jupiter, jd: Astro.julianDate(when)))
        let h = Astro.equatorialToHorizontal(ra: radec.ra, dec: radec.dec, lat: 42.28, lst: lst)
        t.update(rotation: TestSupport.rotation(alt: h.alt, az: h.az), latitude: 42.28, longitude: -83.74, date: when)
        let j = try unwrap(t.bodies.first { $0.body == .jupiter })
        eq(j.x, 0, accuracy: 0.01); eq(j.y, 0, accuracy: 0.01)
        isTrue(!t.bodies.contains { $0.body == .sun }, "the Sun is below the horizon, far outside this view")
        t.showSky = false
        isTrue(t.bodies.isEmpty)
    }
}
