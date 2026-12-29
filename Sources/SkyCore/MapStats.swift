import Foundation

/// How well the bundled catalog lines up with the bundled ED system map. Drives the in-app debug view.
public struct MapStats {
    public struct Row { public let label: String; public let total: Int; public let matched: Int
        public var percentMatched: Double { total == 0 ? 0 : 100 * Double(matched) / Double(total) } }

    public let total: Int, matched: Int
    public let byMagnitude: [Row], byDistance: [Row], byNameKind: [Row]
    public let unmatched: [Star]
    public var unmatchedPercent: Double { total == 0 ? 0 : 100 * Double(total - matched) / Double(total) }

    public init(catalog: StarCatalog, map: EDSystemMap) {
        func tally(_ key: (Star) -> String, order: [String]) -> [Row] {
            var t: [String: (Int, Int)] = [:]
            for s in catalog.stars { let k = key(s); var v = t[k] ?? (0, 0); v.0 += 1; if map.system(for: s) != nil { v.1 += 1 }; t[k] = v }
            return order.compactMap { k in t[k].map { Row(label: k, total: $0.0, matched: $0.1) } }
        }
        total = catalog.stars.count
        matched = catalog.stars.filter { map.system(for: $0) != nil }.count
        unmatched = catalog.stars.filter { map.system(for: $0) == nil }
        let mags = ["mag < 1", "mag 1–2", "mag 2–3", "mag 3–4", "mag 4–5", "mag 5–6", "mag 6+"]
        byMagnitude = tally({ $0.mag < 1 ? mags[0] : mags[min(Int($0.mag) , 6)] }, order: mags)
        let dists = ["≤ 50 ly", "50–100 ly", "100–200 ly", "200–500 ly", "500–1000 ly", "> 1000 ly", "unknown"]
        byDistance = tally({ s in
            guard let d = s.distanceLy else { return "unknown" }
            return d <= 50 ? dists[0] : d <= 100 ? dists[1] : d <= 200 ? dists[2] : d <= 500 ? dists[3] : d <= 1000 ? dists[4] : dists[5]
        }, order: dists)
        let kinds = ["proper name", "Bayer", "Flamsteed", "Gliese/GJ", "HIP only", "HD only", "other"]
        byNameKind = tally({ s in
            if let p = s.proper, !p.isEmpty { return kinds[0] }
            if Designations.bayerName(s) != nil { return kinds[1] }
            if s.flamsteed != nil, let c = s.constellation, Designations.genitive[c] != nil { return kinds[2] }
            if s.gliese != nil { return kinds[3] }
            if s.hip != nil { return kinds[4] }
            return s.hd != nil ? kinds[5] : kinds[6]
        }, order: kinds)
    }

    public func report(mapGenerated: String, inView: (total: Int, matched: Int)?, extra: [String] = []) -> String {
        func pct(_ n: Int, _ d: Int) -> String { d == 0 ? "–" : String(format: "%.1f%%", 100 * Double(n) / Double(d)) }
        func rows(_ title: String, _ r: [Row]) -> [String] {
            ["", title] + r.map { String(format: "  %-12@ %5d stars, %5d unmatched (%@)", $0.label as NSString, $0.total, $0.total - $0.matched, pct($0.total - $0.matched, $0.total)) }
        }
        var l = ["ED Sky Spotter debug stats",
                 "catalog: \(total) stars (HYG, mag ≤ 6.5) · ED map generated \(mapGenerated.isEmpty ? "?" : mapGenerated)",
                 "matched to an ED system: \(matched) (\(pct(matched, total)))",
                 "UNMATCHED: \(total - matched) (\(pct(total - matched, total)))"]
        if let v = inView { l.append("in view right now: \(v.total) stars, \(v.total - v.matched) unmatched (\(pct(v.total - v.matched, v.total)))") }
        l += rows("by magnitude", byMagnitude) + rows("by distance", byDistance) + rows("by best name", byNameKind)
        if !extra.isEmpty { l += [""] + extra }
        return l.joined(separator: "\n")
    }
}
