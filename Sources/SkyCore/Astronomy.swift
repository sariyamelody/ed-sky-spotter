import Foundation

public struct Vec3: Equatable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    /// Angle between two unit vectors, in degrees.
    public func angle(to o: Vec3) -> Double {
        // atan2 form is accurate for tiny and near-180° separations.
        let c = Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
        return atan2((c.x * c.x + c.y * c.y + c.z * c.z).squareRoot(), dot(o)) * 180 / .pi
    }
}

@inline(__always) func rad(_ d: Double) -> Double { d * .pi / 180 }
@inline(__always) func deg(_ r: Double) -> Double { r * 180 / .pi }
func wrap360(_ d: Double) -> Double { let m = d.truncatingRemainder(dividingBy: 360); return m < 0 ? m + 360 : m }

public enum Astro {
    public static func julianDate(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 + 2440587.5 }

    /// Greenwich mean sidereal time in degrees.
    public static func gmst(jd: Double) -> Double {
        let d = jd - 2451545.0, t = d / 36525
        return wrap360(280.46061837 + 360.98564736629 * d + 0.000387933 * t * t - t * t * t / 38710000)
    }

    /// Local sidereal time in degrees for an east-positive longitude.
    public static func lst(date: Date, longitude: Double) -> Double {
        wrap360(gmst(jd: julianDate(date)) + longitude)
    }

    public static func unit(raDeg: Double, decDeg: Double) -> Vec3 {
        let a = rad(raDeg), d = rad(decDeg)
        return Vec3(cos(d) * cos(a), cos(d) * sin(a), sin(d))
    }

    public static func raDec(of v: Vec3) -> (ra: Double, dec: Double) {
        (wrap360(deg(atan2(v.y, v.x))), deg(asin(max(-1, min(1, v.z)))))
    }

    /// Horizontal (altitude, azimuth from true north through east) → equatorial *of date*.
    public static func horizontalToEquatorial(alt: Double, az: Double, lat: Double, lst: Double) -> (ra: Double, dec: Double) {
        let a = rad(alt), z = rad(az), p = rad(lat)
        let n = cos(a) * cos(z), e = cos(a) * sin(z), u = sin(a)
        let sinDec = cos(p) * n + sin(p) * u              // component along the celestial pole
        let q = -sin(p) * n + cos(p) * u                  // component toward the meridian/equator point
        let h = deg(atan2(-e, q))                         // hour angle, westward positive
        return (wrap360(lst - h), deg(asin(max(-1, min(1, sinDec)))))
    }

    /// Equatorial *of date* → horizontal (altitude, azimuth from true north through east).
    public static func equatorialToHorizontal(ra: Double, dec: Double, lat: Double, lst: Double) -> (alt: Double, az: Double) {
        let h = rad(lst - ra), d = rad(dec), p = rad(lat)
        let sinAlt = sin(d) * sin(p) + cos(d) * cos(p) * cos(h)
        let alt = asin(max(-1, min(1, sinAlt)))
        let east = -cos(d) * sin(h)
        let north = sin(d) * cos(p) - cos(d) * sin(p) * cos(h)
        return (deg(alt), wrap360(deg(atan2(east, north))))
    }

    /// Rotates a direction expressed in the mean equator/equinox *of date* back to J2000 (IAU 1976 precession).
    public static func precessToJ2000(_ v: Vec3, jd: Double) -> Vec3 {
        let t = (jd - 2451545.0) / 36525
        let asec = Double.pi / 648000
        let zeta = (2306.2181 * t + 0.30188 * t * t + 0.017998 * t * t * t) * asec
        let zed = (2306.2181 * t + 1.09468 * t * t + 0.018203 * t * t * t) * asec
        let theta = (2004.3109 * t - 0.42665 * t * t - 0.041833 * t * t * t) * asec
        let (cz, sz, cZ, sZ, ct, st) = (cos(zeta), sin(zeta), cos(zed), sin(zed), cos(theta), sin(theta))
        // P maps J2000 → date; we apply its transpose.
        let p = [[cz * ct * cZ - sz * sZ, -sz * ct * cZ - cz * sZ, -st * cZ],
                 [cz * ct * sZ + sz * cZ, -sz * ct * sZ + cz * cZ, -st * sZ],
                 [cz * st, -sz * st, ct]]
        return Vec3(p[0][0] * v.x + p[1][0] * v.y + p[2][0] * v.z,
                    p[0][1] * v.x + p[1][1] * v.y + p[2][1] * v.z,
                    p[0][2] * v.x + p[1][2] * v.y + p[2][2] * v.z)
    }

    /// Inverse of `precessToJ2000` — used by tests.
    public static func precessFromJ2000(_ v: Vec3, jd: Double) -> Vec3 {
        let t = (jd - 2451545.0) / 36525
        let asec = Double.pi / 648000
        let zeta = (2306.2181 * t + 0.30188 * t * t + 0.017998 * t * t * t) * asec
        let zed = (2306.2181 * t + 1.09468 * t * t + 0.018203 * t * t * t) * asec
        let theta = (2004.3109 * t - 0.42665 * t * t - 0.041833 * t * t * t) * asec
        let (cz, sz, cZ, sZ, ct, st) = (cos(zeta), sin(zeta), cos(zed), sin(zed), cos(theta), sin(theta))
        let p = [[cz * ct * cZ - sz * sZ, -sz * ct * cZ - cz * sZ, -st * cZ],
                 [cz * ct * sZ + sz * cZ, -sz * ct * sZ + cz * cZ, -st * sZ],
                 [cz * st, -sz * st, ct]]
        return Vec3(p[0][0] * v.x + p[0][1] * v.y + p[0][2] * v.z,
                    p[1][0] * v.x + p[1][1] * v.y + p[1][2] * v.z,
                    p[2][0] * v.x + p[2][1] * v.y + p[2][2] * v.z)
    }
}

public enum Pointing {
    /// Where the back camera points, from a CoreMotion attitude rotation matrix.
    ///
    /// ASSUMPTION (verify on device): with `CMAttitudeReferenceFrame.xTrueNorthZVertical`
    /// (X = true north, Y = west, Z = up) `CMAttitude.rotationMatrix` maps reference → device
    /// coordinates (this is how Apple's pARk sample uses it as a view matrix). The back camera looks along
    /// device −Z, so its direction in the reference frame is −(third row of R).
    /// `m` is row-major: m11 m12 m13 m21 m22 m23 m31 m32 m33.
    public static func boresightAltAz(rotation m: [Double]) -> (alt: Double, az: Double) {
        precondition(m.count == 9)
        let north = -m[6], west = -m[7], up = -m[8]
        return (deg(asin(max(-1, min(1, up)))), wrap360(deg(atan2(-west, north))))
    }

    /// Makes the attitude matrix convention self-checking. `gravity` is `CMDeviceMotion.gravity` (device axes).
    /// If R maps reference→device, gravity = R·(0,0,−1) = −(third column); if it maps device→reference,
    /// gravity = −(third row). Returns R in the reference→device form that `boresightAltAz` expects,
    /// transposing when the data say otherwise. Ambiguous cases (e.g. phone flat) are returned unchanged.
    public static func normalized(rotation m: [Double], gravity g: (x: Double, y: Double, z: Double)) -> [Double] {
        func err(_ c: (Double, Double, Double)) -> Double {
            let dx = c.0 - g.x, dy = c.1 - g.y, dz = c.2 - g.z
            return (dx * dx + dy * dy + dz * dz).squareRoot()
        }
        let asColumn = err((-m[2], -m[5], -m[8]))   // reference→device reading
        let asRow = err((-m[6], -m[7], -m[8]))      // device→reference reading
        guard asRow + 0.05 < asColumn else { return m }
        return [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]
    }

    /// Where a star (J2000 unit vector) falls in the camera image, as a tangent-plane offset from the image centre:
    /// +x is screen-right, +y is screen-up, in units of "focal lengths" (multiply by the focal length in points).
    /// nil when the star is behind the camera. `m` is the reference→device matrix (see `boresightAltAz`).
    public static func tangentOffset(of star: Vec3, rotation m: [Double], latitude: Double, longitude: Double, date: Date) -> (x: Double, y: Double)? {
        let v = cameraVector(of: star, rotation: m, latitude: latitude, longitude: longitude, date: date)
        guard v.z < -1e-6 else { return nil }                             // camera looks along device −Z
        return (v.x / -v.z, v.y / -v.z)
    }

    /// A J2000 direction expressed in device axes (+x screen-right, +y screen-up, camera looks along −z).
    /// Unlike `tangentOffset` this is defined for directions behind the camera too, which guidance needs.
    public static func cameraVector(of star: Vec3, rotation m: [Double], latitude: Double, longitude: Double, date: Date) -> Vec3 {
        let jd = Astro.julianDate(date)
        let eq = Astro.raDec(of: Astro.precessFromJ2000(star, jd: jd))
        let h = Astro.equatorialToHorizontal(ra: eq.ra, dec: eq.dec, lat: latitude, lst: Astro.lst(date: date, longitude: longitude))
        let a = rad(h.alt), z = rad(h.az)
        let n = cos(a) * cos(z), w = -cos(a) * sin(z), u = sin(a)       // north, west, up
        return Vec3(m[0] * n + m[1] * w + m[2] * u, m[3] * n + m[4] * w + m[5] * u, m[6] * n + m[7] * w + m[8] * u)
    }

    /// The reference→device matrix for a phone whose back camera points at (alt, az) with its top edge up.
    /// Used by the simulator and tests; the inverse of `boresightAltAz`. Keep alt below 90°.
    public static func rotation(alt: Double, az: Double) -> [Double] {
        let a = rad(alt), z = rad(az)
        let b = (x: cos(a) * cos(z), y: -cos(a) * sin(z), z: sin(a))    // north, west, up
        let zd = (x: -b.x, y: -b.y, z: -b.z)                              // device z = −boresight
        var yd = (x: -b.z * b.x, y: -b.z * b.y, z: 1 - b.z * b.z)         // "up", made perpendicular to the boresight
        let n = (yd.x * yd.x + yd.y * yd.y + yd.z * yd.z).squareRoot()
        yd = (yd.x / n, yd.y / n, yd.z / n)
        let xd = (x: yd.y * zd.z - yd.z * zd.y, y: yd.z * zd.x - yd.x * zd.z, z: yd.x * zd.y - yd.y * zd.x)
        return [xd.x, xd.y, xd.z, yd.x, yd.y, yd.z, zd.x, zd.y, zd.z]
    }

    /// Full pipeline: attitude + place + time → J2000 unit vector to look up in the catalog.
    public static func j2000Direction(rotation m: [Double], latitude: Double, longitude: Double, date: Date) -> (dir: Vec3, alt: Double, az: Double, ra: Double, dec: Double) {
        let (alt, az) = boresightAltAz(rotation: m)
        let lst = Astro.lst(date: date, longitude: longitude)
        let ofDate = Astro.horizontalToEquatorial(alt: alt, az: az, lat: latitude, lst: lst)
        let dir = Astro.precessToJ2000(Astro.unit(raDeg: ofDate.ra, decDeg: ofDate.dec), jd: Astro.julianDate(date))
        let j = Astro.raDec(of: dir)
        return (dir, alt, az, j.ra, j.dec)
    }
}
