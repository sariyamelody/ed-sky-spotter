import Foundation

/// Elite: Dangerous galactic coordinates (light years, Sol at the origin).
public struct EDPosition: Equatable, Codable {
    public var x: Double, y: Double, z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    public var distanceFromSol: Double { (x * x + y * y + z * z).squareRoot() }
    public func distance(to o: EDPosition) -> Double {
        let dx = x - o.x, dy = y - o.y, dz = z - o.z
        return (dx * dx + dy * dy + dz * dz).squareRoot()
    }
}

public enum EDCoordinates {
    public static let lightYearsPerParsec = 3.26156

    /// Equatorial → galactic matrix (Blaauw et al. 1960), which is defined for **B1950** coordinates. Elite's galaxy
    /// applies it to J2000 positions (HYG/Hipparcos), so ED sits ≈0.70° (50 years of precession) off the real
    /// galactic frame. Using the same matrix reproduces ED exactly: for 6,451 name-matched stars the median error
    /// is 0.033 ly, i.e. ED's own 1/32 ly coordinate rounding (98.7% within 0.1 ly). Distances agree exactly and no
    /// proper motion is applied: positions are the real J2000 ones.
    private static let m: [[Double]] = [
        [-0.0669887394, -0.8727558192, -0.4835389140],
        [0.4927284661, -0.4503469580, 0.7445846332],
        [-0.8676008112, -0.1883746017, 0.4601997848],
    ]

    /// ED axes relative to galactic (X toward the galactic centre): ed.x = −Y_gal, ed.y = Z_gal, ed.z = X_gal.
    public static func position(raDeg: Double, decDeg: Double, distanceLy: Double) -> EDPosition {
        let v = Astro.unit(raDeg: raDeg, decDeg: decDeg)
        let g = (0..<3).map { (m[$0][0] * v.x + m[$0][1] * v.y + m[$0][2] * v.z) * distanceLy }
        return EDPosition(x: -g[1], y: g[2], z: g[0])
    }

    /// Inverse of `position`: the J2000 direction from Sol toward an ED position (nil for Sol itself).
    public static func direction(to p: EDPosition) -> Vec3? {
        guard p.distanceFromSol > 1e-9 else { return nil }
        let g = [p.z, -p.x, p.y]                                          // galactic X, Y, Z
        let e = (0..<3).map { m[0][$0] * g[0] + m[1][$0] * g[1] + m[2][$0] * g[2] }   // transpose = inverse
        let n = (e[0] * e[0] + e[1] * e[1] + e[2] * e[2]).squareRoot()
        return Vec3(e[0] / n, e[1] / n, e[2] / n)
    }
}
