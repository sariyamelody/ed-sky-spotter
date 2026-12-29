import Foundation

public struct Star: Codable, Identifiable, Hashable {
    public let id: Int
    public let raDeg: Double
    public let decDeg: Double
    public let mag: Double
    public let distParsecs: Double?
    public let proper: String?
    public let bayer: String?     // e.g. "Alp", "Pi-1"
    public let flamsteed: String?
    public let constellation: String?
    public let spectral: String?
    public let hip: Int?, hd: Int?, hr: Int?
    public let gliese: String?    // e.g. "Gl 551", "GJ 3002"
    public let absMag: Double?
    public let luminosity: Double?   // × Sol
    public let colorIndex: Double?   // B−V
    public let variability: String?

    enum CodingKeys: String, CodingKey {
        case id, raDeg = "ra", decDeg = "dec", mag = "m", distParsecs = "d", proper = "n", bayer = "b",
             flamsteed = "f", constellation = "c", spectral = "sp", hip, hd, hr, gliese = "gl", absMag = "am", luminosity = "lum", colorIndex = "ci", variability = "v"
    }

    public var distanceLy: Double? { distParsecs.map { $0 * EDCoordinates.lightYearsPerParsec } }
    /// Surface temperature estimated from B−V (Ballesteros 2012), kelvin.
    public var temperatureK: Double? {
        guard let bv = colorIndex else { return nil }
        return 4600 * (1 / (0.92 * bv + 1.7) + 1 / (0.92 * bv + 0.62))
    }

    /// "A — white", "K — orange", from the first spectral letter.
    public var spectralClassName: String? {
        guard let c = spectral?.first(where: { $0.isLetter }), let d = Self.classColours[c] else { return nil }
        return "\(c) — \(d)"
    }
    static let classColours: [Character: String] = ["O": "blue", "B": "blue-white", "A": "white", "F": "yellow-white",
                                                    "G": "yellow", "K": "orange", "M": "red", "C": "carbon", "S": "red giant (S)"]

    public var direction: Vec3 { Astro.unit(raDeg: raDeg, decDeg: decDeg) }

    public var edPosition: EDPosition? {
        distanceLy.map { EDCoordinates.position(raDeg: raDeg, decDeg: decDeg, distanceLy: $0) }
    }

    /// Human label: proper name, else Bayer/Flamsteed designation, else catalogue number.
    public var displayName: String {
        if let proper, !proper.isEmpty { return proper }
        if let b = Designations.bayerName(self) { return b }
        if let f = flamsteed, let c = constellation, let g = Designations.genitive[c] { return "\(f) \(g)" }
        if let hip { return "HIP \(hip)" }
        if let hd { return "HD \(hd)" }
        return "Star \(id)"
    }
}

public struct StarMatch: Identifiable {
    public let star: Star
    public let separation: Double   // degrees from the reticle centre
    public var id: Int { star.id }
}

public final class StarCatalog {
    public let stars: [Star]
    private let dirs: [Vec3]

    public init(stars: [Star]) {
        self.stars = stars
        self.dirs = stars.map(\.direction)
    }

    public static func loadBundled() throws -> StarCatalog {
        guard let url = Bundle.module.url(forResource: "stars", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return StarCatalog(stars: try JSONDecoder().decode([Star].self, from: Data(contentsOf: url)))
    }

    /// Every star within `radius` degrees of `dir`, unordered (for the AR overlay).
    public func stars(within radius: Double, of dir: Vec3) -> [Star] {
        let cosR = cos(rad(radius))
        return stars.indices.compactMap { dirs[$0].dot(dir) >= cosR ? stars[$0] : nil }
    }

    /// Stars within `radius` degrees of `dir`, best first. Ranking favours closeness but lets a clearly
    /// brighter star win over a faint one that is only slightly nearer the crosshair. Stars fainter than `maxMagnitude` are skipped.
    public func nearest(to dir: Vec3, within radius: Double = 3, limit: Int = 6, maxMagnitude: Double = .infinity) -> [StarMatch] {
        let cosR = cos(rad(radius))
        var hits: [(StarMatch, Double)] = []
        for i in stars.indices where stars[i].mag <= maxMagnitude && dirs[i].dot(dir) >= cosR {
            let sep = dirs[i].angle(to: dir)
            let score = sep + 0.3 * max(0, stars[i].mag + 1.5)
            hits.append((StarMatch(star: stars[i], separation: sep), score))
        }
        return hits.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }
}
