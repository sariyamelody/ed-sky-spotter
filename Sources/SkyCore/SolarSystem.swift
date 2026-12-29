import Foundation

/// The Sun, Moon and naked-eye planets, which move against the stars so they can't live in the catalog.
/// Accuracy is a few arcminutes (planets: JPL's approximate Keplerian elements, valid 1800–2050; Moon: Schlyter's
/// elements with the main perturbations), far finer than phone pointing.
public enum SolarSystem {
    public enum Body: String, CaseIterable {
        case sun = "Sun", moon = "Moon", mercury = "Mercury", venus = "Venus", mars = "Mars", jupiter = "Jupiter", saturn = "Saturn"
    }

    /// J2000 unit vector from the observer to `body`. The Moon includes parallax (up to ~1°) for the observer's place.
    public static func direction(of body: Body, date: Date, latitude: Double, longitude: Double) -> Vec3 {
        let jd = Astro.julianDate(date)
        if body == .moon { return moon(jd: jd, date: date, latitude: latitude, longitude: longitude) }
        let earth = heliocentric(Self.elements[.sun]!, jd: jd)   // "sun" row holds the Earth–Moon barycentre's orbit
        let p = body == .sun ? (x: 0.0, y: 0.0, z: 0.0) : heliocentric(Self.elements[body]!, jd: jd)
        return equatorial(x: p.x - earth.x, y: p.y - earth.y, z: p.z - earth.z)
    }

    /// a (AU), e, I, L, long. perihelion, long. node (degrees) at J2000, then their rates per Julian century.
    /// Standish, "Keplerian Elements for Approximate Positions of the Major Planets", Table 1 (J2000 ecliptic).
    private static let elements: [Body: [Double]] = [
        .mercury: [0.38709927, 0.20563593, 7.00497902, 252.25032350, 77.45779628, 48.33076593,
                   0.00000037, 0.00001906, -0.00594749, 149472.67411175, 0.16047689, -0.12534081],
        .venus: [0.72333566, 0.00677672, 3.39467605, 181.97909950, 131.60246718, 76.67984255,
                 0.00000390, -0.00004107, -0.00078890, 58517.81538729, 0.00268329, -0.27769418],
        .sun: [1.00000261, 0.01671123, -0.00001531, 100.46457166, 102.93768193, 0,
               0.00000562, -0.00004392, -0.01294668, 35999.37244981, 0.32327364, 0],
        .mars: [1.52371034, 0.09339410, 1.84969142, -4.55343205, -23.94362959, 49.55953891,
                0.00001847, 0.00007882, -0.00813131, 19140.30268499, 0.44441088, -0.29257343],
        .jupiter: [5.20288700, 0.04838624, 1.30439695, 34.39644051, 14.72847983, 100.47390909,
                   -0.00011607, -0.00013253, -0.00183714, 3034.74612775, 0.21252668, 0.20469106],
        .saturn: [9.53667594, 0.05386179, 2.48599187, 49.95424423, 92.59887831, 113.66242448,
                  -0.00125060, -0.00050991, 0.00193609, 1222.49362201, -0.41897216, -0.28867794],
    ]

    private static func heliocentric(_ k: [Double], jd: Double) -> (x: Double, y: Double, z: Double) {
        let t = (jd - 2451545) / 36525
        let el = (0..<6).map { k[$0] + k[$0 + 6] * t }
        let (a, e, i, l, peri, node) = (el[0], el[1], rad(el[2]), el[3], el[4], el[5])
        let ex = kepler(meanAnomaly: rad(wrap360(l - peri)), e: e)
        return orbitToEcliptic(xv: a * (cos(ex) - e), yv: a * (1 - e * e).squareRoot() * sin(ex),
                               w: rad(peri - node), node: rad(node), i: i)
    }

    private static func moon(jd: Double, date: Date, latitude: Double, longitude: Double) -> Vec3 {
        let d = jd - 2451543.5
        let node = 125.1228 - 0.0529538083 * d, w = 318.0634 + 0.1643573223 * d, m = wrap360(115.3654 + 13.0649929509 * d)
        let e = 0.0549, a = 60.2666   // Earth radii
        let ex = kepler(meanAnomaly: rad(m), e: e)
        let p = orbitToEcliptic(xv: a * (cos(ex) - e), yv: a * (1 - e * e).squareRoot() * sin(ex), w: rad(w), node: rad(node), i: rad(5.1454))
        var lon = deg(atan2(p.y, p.x)), lat = deg(atan2(p.z, (p.x * p.x + p.y * p.y).squareRoot()))
        var r = (p.x * p.x + p.y * p.y + p.z * p.z).squareRoot()
        // Main perturbations by the Sun.
        let ms = 356.0470 + 0.9856002585 * d, ls = ms + 282.9404 + 4.70935e-5 * d
        let lm = m + w + node, dd = lm - ls, f = lm - node
        func s(_ x: Double) -> Double { sin(rad(x)) }
        lon += -1.274 * s(m - 2 * dd) + 0.658 * s(2 * dd) - 0.186 * s(ms) - 0.059 * s(2 * m - 2 * dd) - 0.057 * s(m - 2 * dd + ms)
            + 0.053 * s(m + 2 * dd) + 0.046 * s(2 * dd - ms) + 0.041 * s(m - ms) - 0.035 * s(dd) - 0.031 * s(m + ms)
            - 0.015 * s(2 * f - 2 * dd) + 0.011 * s(m - 4 * dd)
        lat += -0.173 * s(f - 2 * dd) - 0.055 * s(m - f - 2 * dd) - 0.046 * s(m + f - 2 * dd) + 0.033 * s(f + 2 * dd) + 0.017 * s(2 * m + f)
        r += -0.58 * cos(rad(m - 2 * dd)) - 0.46 * cos(rad(2 * dd))
        lon -= 3.82394e-5 * d   // equinox of date → J2000
        let g = equatorial(x: r * cos(rad(lat)) * cos(rad(lon)), y: r * cos(rad(lat)) * sin(rad(lon)), z: r * sin(rad(lat)))
        // Parallax: move from Earth's centre to the observer, in the frame of date where the observer's position is simple.
        let ofDate = Astro.precessFromJ2000(g, jd: jd), lst = rad(Astro.lst(date: date, longitude: longitude)), la = rad(latitude)
        let topo = Vec3(r * ofDate.x - cos(la) * cos(lst), r * ofDate.y - cos(la) * sin(lst), r * ofDate.z - sin(la))
        let n = topo.dot(topo).squareRoot()
        return Astro.precessToJ2000(Vec3(topo.x / n, topo.y / n, topo.z / n), jd: jd)
    }

    private static func kepler(meanAnomaly m: Double, e: Double) -> Double {
        var ex = m + e * sin(m)
        for _ in 0..<8 { ex -= (ex - e * sin(ex) - m) / (1 - e * cos(ex)) }
        return ex
    }

    private static func orbitToEcliptic(xv: Double, yv: Double, w: Double, node: Double, i: Double) -> (x: Double, y: Double, z: Double) {
        (x: (cos(w) * cos(node) - sin(w) * sin(node) * cos(i)) * xv + (-sin(w) * cos(node) - cos(w) * sin(node) * cos(i)) * yv,
         y: (cos(w) * sin(node) + sin(w) * cos(node) * cos(i)) * xv + (-sin(w) * sin(node) + cos(w) * cos(node) * cos(i)) * yv,
         z: sin(w) * sin(i) * xv + cos(w) * sin(i) * yv)
    }

    /// J2000 ecliptic → J2000 equatorial unit vector.
    private static func equatorial(x: Double, y: Double, z: Double) -> Vec3 {
        let eps = rad(23.43928)
        let v = Vec3(x, y * cos(eps) - z * sin(eps), y * sin(eps) + z * cos(eps))
        let n = v.dot(v).squareRoot()
        return Vec3(v.x / n, v.y / n, v.z / n)
    }
}
