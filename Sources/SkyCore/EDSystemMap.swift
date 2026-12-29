import Foundation

/// A real star's Elite: Dangerous system, as recorded in the bundled snapshot.
public struct EDSystemRef: Codable, Equatable, Hashable {
    public var name: String
    public var id: Int?
    public var id64: Int?
    public var x: Double, y: Double, z: Double
    /// "position" when the star was paired with this system by where it is rather than by name (ED often uses
    /// different names from the catalogue, e.g. ED's "Atik" is ζ Persei); `offsetLy` is how far apart they sit.
    public var via: String?
    public var offsetLy: Double?
    public var position: EDPosition { .init(x: x, y: y, z: z) }
    public var inaraURL: URL { Inara.systemURL(name: name) }
    public init(name: String, id: Int?, id64: Int? = nil, x: Double, y: Double, z: Double, via: String? = nil, offsetLy: Double? = nil) {
        self.name = name; self.id = id; self.id64 = id64; self.x = x; self.y = y; self.z = z; self.via = via; self.offsetLy = offsetLy
    }
}

/// Offline star → ED system lookup, built once by `build-ed-map` and bundled with the app, so aiming at a
/// star needs no network at all. Keys are catalog star ids.
public struct EDSystemMap: Codable {
    public var generated: String
    public var systems: [String: EDSystemRef]

    public static let empty = EDSystemMap(generated: "", systems: [:])
    public func system(for star: Star) -> EDSystemRef? { systems[String(star.id)] }

    /// Case-insensitive lookup by system name (linear scan; only used when you type a name).
    public func system(named name: String) -> EDSystemRef? {
        systems.values.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public static func loadBundled() -> EDSystemMap {
        guard let url = Bundle.module.url(forResource: "ed_systems", withExtension: "json"),
              let data = try? Data(contentsOf: url), let map = try? JSONDecoder().decode(EDSystemMap.self, from: data) else { return .empty }
        return map
    }

    /// Every name worth looking up, de-duplicated case-insensitively, plus per-star priority lists.
    public static func candidateNames(catalog: StarCatalog) -> (perStar: [(Star, [String])], unique: [String]) {
        let perStar = catalog.stars.map { ($0, SystemNames.candidates(for: $0)) }
        var seen = Set<String>(), unique: [String] = []
        for (_, names) in perStar { for n in names where seen.insert(n.lowercased()).inserted { unique.append(n) } }
        return (perStar, unique)
    }

    /// Picks, per star, the first candidate name that exists and sits where the real star does.
    public static func assemble(perStar: [(Star, [String])], found: [String: EDSystemRef], generated: String) -> EDSystemMap {
        var out: [String: EDSystemRef] = [:]
        for (star, names) in perStar {
            let expected = star.edPosition
            for n in names {
                guard let r = found[n.lowercased()] else { continue }
                if let e = expected, !EDSMClient.plausible(r.position, expected: e) { continue }
                out[String(star.id)] = r; break
            }
        }
        return EDSystemMap(generated: generated, systems: out)
    }

    /// A system seen in the dump near a star's expected position or carrying one of its candidate names.
    public struct DumpHit: Codable, Equatable {
        public var name: String; public var id: Int?; public var id64: Int?
        public var x: Double, y: Double, z: Double
        public var offset: Double?     // ranking score (ly): sideways error, plus a fifth of the distance gap
        public var angle: Double?      // degrees between the star's expected direction and this system's
        public var dr: Double?         // this system's distance minus the star's expected distance (ly)
        var ref: EDSystemRef { EDSystemRef(name: name, id: id, id64: id64, x: x, y: y, z: z) }
    }
    public struct StarDumpMatches: Codable { public var id: Int; public var nameHits: [DumpHit]; public var near: [DumpHit] }

    /// Position fallback, direction first. ED shares the catalogue's directions to ~0.01° after the frame fix, but
    /// ~1% of stars (multiples, revised parallaxes) sit at a different distance. So: the nearest catalogue-named
    /// system along the expected direction (within max(0.05°, the angle that 0.15 ly subtends)), whose distance is
    /// within −25%/+35% (and 150 ly), and clearly better (3×) than any runner-up that also passes.
    public static func acceptNearest(_ near: [DumpHit], distanceLy: Double?) -> DumpHit? {
        guard let d = distanceLy else { return nil }
        let gate = max(0.05, atan(0.15 / d) * 180 / .pi)
        let ok = near.filter { h in
            guard let a = h.angle, let dr = h.dr, let o = h.offset else { return false }
            _ = o; return a <= gate && dr >= -0.25 * d && dr <= 0.35 * d && abs(dr) <= 150   // a 0.8° null test only ever produced gaps > 240 ly
        }.sorted { $0.offset! < $1.offset! }
        guard let first = ok.first else { return nil }
        if ok.count > 1, ok[1].offset! < 3 * max(first.offset!, 0.05) { return nil }
        return first
    }

    /// A catalogue-numbered ED name ("HIP 123", "HD 456", "HR 7", "Gliese 8") that disagrees with the star's own number
    /// of that kind belongs to a neighbour or companion, so it can't be this star even if it sits close by.
    static func contradicts(edName: String, star: Star) -> Bool {
        let parts = edName.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let n = Int(parts[1].prefix { $0.isNumber }), parts[1].allSatisfy({ $0.isNumber }) else { return false }
        switch parts[0].uppercased() {
        case "HIP": return star.hip.map { $0 != n } ?? false
        case "HD": return star.hd.map { $0 != n } ?? false
        case "HR": return star.hr.map { $0 != n } ?? false
        default: return false
        }
    }

    /// Name matches first (as before: the name must also sit where the real star does), then position matches for
    /// the rest. A system can belong to one star only: name matches win, then the closer position match.
    public static func assemble(perStar: [(Star, [String])], matches: [Int: StarDumpMatches], generated: String) -> EDSystemMap {
        var out: [String: EDSystemRef] = [:]
        var claimed = Set<Int>()
        for (star, names) in perStar {
            guard let m = matches[star.id] else { continue }
            let byName = Dictionary(m.nameHits.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            let expected = star.edPosition
            for n in names {
                guard let h = byName[n.lowercased()] else { continue }
                if let e = expected, !EDSMClient.plausible(h.ref.position, expected: e) { continue }
                out[String(star.id)] = h.ref; if let i = h.id { claimed.insert(i) }; break
            }
        }
        var bids: [Int: (star: Star, hit: DumpHit)] = [:]       // system id → best position claim
        for (star, _) in perStar where out[String(star.id)] == nil {
            // Systems already taken by a name match leave the pool first, so they can neither block nor win a position match.
            guard let m = matches[star.id],
                  let h = acceptNearest(m.near.filter { !($0.id.map(claimed.contains) ?? false) && !contradicts(edName: $0.name, star: star) }, distanceLy: star.distanceLy),
                  let sid = h.id else { continue }
            if let cur = bids[sid], cur.hit.offset! <= h.offset! { continue }   // closer claim wins
            bids[sid] = (star, h)
        }
        for (_, b) in bids {
            var r = b.hit.ref
            let gap = b.star.edPosition.map { $0.distance(to: r.position) } ?? b.hit.offset!
            // "position": the system sits where the star does (≈ as reliable as a name match). "direction": same
            // bearing but ED's distance differs from the catalogue's, so worth a warning.
            r.via = gap <= 0.15 ? "position" : "direction"; r.offsetLy = (gap * 10).rounded() / 10
            out[String(b.star.id)] = r
        }
        return EDSystemMap(generated: generated, systems: out)
    }

    /// Resolves every catalog star against the EDSM API in big batches (≈200 requests). Prefer the bulk dump
    /// (`DumpScanner`) for the one-off build; this is for small refreshes.
    public static func build(catalog: StarCatalog, client: EDSMClient, batchSize: Int = 200, pace: Duration = .seconds(3),
                             maxRetries: Int = 5, generated: String,
                             progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws -> EDSystemMap {
        let (perStar, unique) = candidateNames(catalog: catalog)
        var found: [String: EDSystemRef] = [:]
        let chunks = stride(from: 0, to: unique.count, by: batchSize).map { Array(unique[$0..<min($0 + batchSize, unique.count)]) }
        for (i, chunk) in chunks.enumerated() {
            var attempt = 0
            while true {
                do { for r in try await client.systems(named: chunk) { found[r.name.lowercased()] = r }; break }
                catch let e as EDSMError {
                    attempt += 1; if attempt > maxRetries { throw e }
                    if case .rateLimited(let r) = e { try await Task.sleep(for: .seconds(r ?? 120)) } else if case .http(let c) = e, c >= 500 { try await Task.sleep(for: .seconds(10)) } else { throw e }
                } catch {
                    attempt += 1; if attempt > maxRetries { throw error }
                    FileHandle.standardError.write(Data("batch \(i + 1) failed (\(error)); retry \(attempt)\n".utf8))
                    try await Task.sleep(for: .seconds(5 * Double(attempt)))
                }
            }
            progress(i + 1, chunks.count)
            if i + 1 < chunks.count { try await Task.sleep(for: pace) }
        }
        return assemble(perStar: perStar, found: found, generated: generated)
    }
}

/// Streams an EDSM nightly dump (`systemsWithCoordinates.json.gz`, gunzipped): one system per line, e.g.
/// `    {"name":"Sol","coords":{"x":0,"y":0,"z":0},"id":27,...},`. Only lines whose name is wanted are JSON-decoded.
public struct DumpScanner {
    public private(set) var found: [String: EDSystemRef] = [:]
    public private(set) var linesSeen = 0
    private let wanted: Set<String>
    private var tail = Data()
    private struct Line: Decodable { let name: String; let id: Int?; let id64: Int?; let coords: C?; struct C: Decodable { let x, y, z: Double } }

    /// `wanted` must be lower-cased.
    public init(wanted: Set<String>) { self.wanted = wanted }

    public mutating func feed(_ chunk: Data) {
        var data = tail; data.append(chunk)
        var start = data.startIndex
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            let bytes = buf.bindMemory(to: UInt8.self)
            var i = 0
            while i < bytes.count {
                if bytes[i] == 0x0A { handle(UnsafeBufferPointer(rebasing: bytes[(start - data.startIndex)..<i])); start = data.startIndex + i + 1 }
                i += 1
            }
        }
        tail = Data(data[start...])
    }

    public mutating func finish() { if !tail.isEmpty { tail.withUnsafeBytes { handle($0.bindMemory(to: UInt8.self)) }; tail = Data() } }

    private mutating func handle(_ line: UnsafeBufferPointer<UInt8>) {
        linesSeen += 1
        let key: [UInt8] = Array(#""name":""#.utf8)
        guard let hit = Self.find(key, in: line) else { return }
        let open = Self.objectStart(line)
        var j = hit + key.count
        let nameStart = j
        while j < line.count, line[j] != 0x22 { if line[j] == 0x5C { return }; j += 1 }   // skip escaped names
        guard j < line.count, let name = String(bytes: line[nameStart..<j], encoding: .utf8), wanted.contains(name.lowercased()) else { return }
        var end = line.count
        while end > open, line[end - 1] == 0x2C || line[end - 1] == 0x20 || line[end - 1] == 0x0D { end -= 1 }
        guard let row = try? JSONDecoder().decode(Line.self, from: Data(line[open..<end])), let c = row.coords else { return }
        found[row.name.lowercased()] = EDSystemRef(name: row.name, id: row.id, id64: row.id64, x: c.x, y: c.y, z: c.z)
    }

    private static func objectStart(_ line: UnsafeBufferPointer<UInt8>) -> Int {
        var i = 0
        while i < line.count, line[i] != 0x7B { i += 1 }    // '{'
        return i
    }

    private static func find(_ key: [UInt8], in line: UnsafeBufferPointer<UInt8>) -> Int? {
        guard line.count >= key.count else { return nil }
        var i = 0
        while i < min(line.count - key.count, 120) {    // key order varies between dumps; the name is always near the start
            if line[i] == key[0], (1..<key.count).allSatisfy({ line[i + $0] == key[$0] }) { return i }
            i += 1
        }
        return nil
    }
}
