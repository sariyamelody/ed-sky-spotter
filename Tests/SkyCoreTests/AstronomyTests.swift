import Testing
import Foundation
@testable import SkyCore

@Suite struct AstronomyTests {
    @Test func testGMSTAtJ2000() {
        eq(Astro.gmst(jd: 2451545.0), 280.46061837, accuracy: 1e-6)
    }

    @Test func testHorizontalEquatorialRoundTrip() {
        for (ra, dec, lat, lst) in [(10.0, 20.0, 40.0, 100.0), (200.0, -35.0, -33.9, 12.0), (310.0, 70.0, 51.5, 250.0)] {
            let h = Astro.equatorialToHorizontal(ra: ra, dec: dec, lat: lat, lst: lst)
            let e = Astro.horizontalToEquatorial(alt: h.alt, az: h.az, lat: lat, lst: lst)
            eq(e.ra, ra, accuracy: 1e-8); eq(e.dec, dec, accuracy: 1e-8)
        }
    }

    @Test func testUpperCulminationIsDueSouthAtComplementaryAltitude() {
        let h = Astro.equatorialToHorizontal(ra: 123, dec: 20, lat: 40, lst: 123)   // hour angle 0
        eq(h.alt, 70, accuracy: 1e-9); eq(h.az, 180, accuracy: 1e-9)
    }

    @Test func testEastRisesInTheEast() {
        // Hour angle −6h (star 6h east of meridian) on the equator → due east, on the horizon.
        let h = Astro.equatorialToHorizontal(ra: 0, dec: 0, lat: 0, lst: 270)
        eq(h.alt, 0, accuracy: 1e-9); eq(h.az, 90, accuracy: 1e-9)
    }

    @Test func testPolarisAltitudeEqualsLatitudeAnyTime() throws {
        let polaris = try unwrap(StarCatalog.loadBundled().stars.first { $0.proper == "Polaris" })
        let date = Date(timeIntervalSince1970: 1_796_000_000)  // Dec 2026
        let jd = Astro.julianDate(date)
        let ofDate = Astro.raDec(of: Astro.precessFromJ2000(polaris.direction, jd: jd))
        for lon in [-122.0, 0, 151.0] {
            let h = Astro.equatorialToHorizontal(ra: ofDate.ra, dec: ofDate.dec, lat: 40, lst: Astro.lst(date: date, longitude: lon))
            eq(h.alt, 40, accuracy: 1.1)         // within ~ its 0.6° offset from the pole
            isTrue(h.az < 3 || h.az > 357)
        }
    }

    @Test func testPrecessionMovesPolarisTowardsPoleAbout0_12Degrees() throws {
        let jd = Astro.julianDate(Date(timeIntervalSince1970: 1_796_000_000))
        let v = Astro.unit(raDeg: 37.9546, decDeg: 89.2641)
        let now = Astro.raDec(of: Astro.precessFromJ2000(v, jd: jd))
        eq(now.dec, 89.38, accuracy: 0.02)
        eq(Astro.precessToJ2000(Astro.precessFromJ2000(v, jd: jd), jd: jd).angle(to: v), 0, accuracy: 1e-9)
        eq(Astro.precessToJ2000(v, jd: 2451545.0).angle(to: v), 0, accuracy: 1e-9)
    }

    // MARK: Phone attitude

    @Test func testBoresightFlatOnTableLooksDown() {
        let r = Pointing.boresightAltAz(rotation: [1, 0, 0, 0, 1, 0, 0, 0, 1])
        eq(r.alt, -90, accuracy: 1e-9)
    }

    @Test func testBoresightUprightFacingNorthAndEast() {
        let north = Pointing.boresightAltAz(rotation: [0, -1, 0, 0, 0, 1, -1, 0, 0])
        eq(north.alt, 0, accuracy: 1e-9); eq(north.az, 0, accuracy: 1e-9)
        let east = Pointing.boresightAltAz(rotation: [-1, 0, 0, 0, 0, 1, 0, 1, 0])
        eq(east.alt, 0, accuracy: 1e-9); eq(east.az, 90, accuracy: 1e-9)
    }

    @Test func testBoresightTiltedUp45() {
        // Facing north, tilted back 45°: boresight = (cos45, 0, sin45) in (north, west, up).
        let c = 0.5.squareRoot()
        let r = Pointing.boresightAltAz(rotation: TestSupport.rotation(alt: 45, az: 0))
        eq(r.alt, 45, accuracy: 1e-9); eq(r.az, 0, accuracy: 1e-9)
        _ = c
    }
}

@Suite struct AttitudeConventionTests {
    /// Gravity (device axes) a phone with reference→device matrix R would report: −(third column).
    func gravity(_ r: [Double]) -> (x: Double, y: Double, z: Double) { (-r[2], -r[5], -r[8]) }
    func transpose(_ m: [Double]) -> [Double] { [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]] }

    @Test func normalizationRecoversEitherConvention() {
        for (alt, az) in [(30.0, 100.0), (55.0, 250.0), (10.0, 5.0), (70.0, 180.0)] {
            let r = TestSupport.rotation(alt: alt, az: az)
            eq(Pointing.normalized(rotation: r, gravity: gravity(r)), r)                 // already ref→device
            let back = Pointing.normalized(rotation: transpose(r), gravity: gravity(r)) // transposed input
            for (a, b) in zip(back, r) { eq(a, b, accuracy: 1e-12) }
            let aa = Pointing.boresightAltAz(rotation: back)
            eq(aa.alt, alt, accuracy: 1e-9); eq(aa.az, az, accuracy: 1e-9)
        }
    }

    @Test func flatPhoneIsAmbiguousAndLeftAlone() {
        let flat: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        eq(Pointing.normalized(rotation: flat, gravity: (0, 0, -1)), flat)
    }
}

@Suite struct ProjectionTests {
    let date = Date(timeIntervalSince1970: 1_796_000_000), lat = 40.0, lon = -75.0

    /// J2000 direction of the sky point at (alt, az) for this observer.
    func star(alt: Double, az: Double) -> Vec3 {
        let eq = Astro.horizontalToEquatorial(alt: alt, az: az, lat: lat, lst: Astro.lst(date: date, longitude: lon))
        return Astro.precessToJ2000(Astro.unit(raDeg: eq.ra, decDeg: eq.dec), jd: Astro.julianDate(date))
    }
    func offset(_ alt: Double, _ az: Double, aimedAt a: (Double, Double) = (40, 100)) -> (x: Double, y: Double)? {
        Pointing.tangentOffset(of: star(alt: alt, az: az), rotation: TestSupport.rotation(alt: a.0, az: a.1), latitude: lat, longitude: lon, date: date)
    }

    @Test func boresightStarIsAtCentre() {
        let o = offset(40, 100)!
        eq(o.x, 0, accuracy: 1e-9); eq(o.y, 0, accuracy: 1e-9)
    }

    @Test func higherStarIsUpOnScreen() {
        let o = offset(41, 100)!
        eq(o.y, tan(1 * .pi / 180), accuracy: 1e-4); eq(o.x, 0, accuracy: 1e-4)
        isTrue(offset(39, 100)!.y < 0)
    }

    @Test func starToTheEastIsRightOnScreen() {
        // 1° of angular separation along the horizon direction at alt 40° is 1/cos(40°)° of azimuth.
        let o = offset(40, 100 + 1 / cos(40 * .pi / 180))!
        eq(o.x, tan(1 * .pi / 180), accuracy: 6e-4)
        isTrue(offset(40, 99)!.x < 0)
    }

    @Test func starBehindTheCameraIsNil() {
        isNil(offset(-40, 280))
    }
}

