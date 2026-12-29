import Foundation
import SkyCore

// Usage:
//   curl -sS -A "…" https://www.edsm.net/dump/systemsWithCoordinates.json.gz | gunzip -c | build-ed-map --dump [out.json]
//   build-ed-map --names [names.txt]   (candidate names, to pre-filter a dump on another machine)
//   build-ed-map --api [out.json]      (≈200 paced API requests; for small refreshes)
let args = Array(CommandLine.arguments.dropFirst())
let mode = args.first ?? "--dump"
let out = URL(fileURLWithPath: args.dropFirst().first ?? "Sources/SkyCore/Resources/ed_systems.json")
let day = String(ISO8601DateFormatter().string(from: Date()).prefix(10))

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

do {
    let catalog = try StarCatalog.loadBundled()
    if mode == "--names" {   // one candidate system name per line, for filtering a dump elsewhere
        let names = EDSystemMap.candidateNames(catalog: catalog).unique.joined(separator: "\n") + "\n"
        try names.write(to: URL(fileURLWithPath: args.dropFirst().first ?? "names.txt"), atomically: true, encoding: .utf8)
        print("wrote \(names.split(separator: "\n").count) names"); exit(0)
    }
    if mode == "--stats" {   // the same report the app's debug sheet shows
        let map = EDSystemMap.loadBundled()
        print(MapStats(catalog: catalog, map: map).report(mapGenerated: map.generated, inView: nil)); exit(0)
    }
    if mode == "--targets" || mode == "--unmatched" {   // JSON lines per catalog star (all, or only those the bundled map lacks) for scripts/match_dump.py   // JSON lines for every catalog star with no ED system in the bundled map, for spot-checking a dump
        let map = EDSystemMap.loadBundled()
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        var lines: [String] = []
        for s in catalog.stars where mode == "--targets" || map.system(for: s) == nil {
            var o: [String: Any] = ["id": s.id, "name": s.displayName, "mag": s.mag, "candidates": SystemNames.candidates(for: s)]
            if let p = s.edPosition, let d = s.distanceLy { o["x"] = p.x; o["y"] = p.y; o["z"] = p.z; o["dist"] = d }
            lines.append(String(data: try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), encoding: .utf8)!)
        }
        try (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
        print("wrote \(lines.count) stars → \(out.path)"); exit(0)
    }
    if mode == "--merge" {   // apply scripts/match_dump.py output: name matches, then position matches
        let data = try Data(contentsOf: URL(fileURLWithPath: args.dropFirst().first ?? "matches.json"))
        struct File: Codable { var results: [EDSystemMap.StarDumpMatches] }
        let file = try JSONDecoder().decode(File.self, from: data)
        let map = EDSystemMap.assemble(perStar: EDSystemMap.candidateNames(catalog: catalog).perStar,
                                       matches: Dictionary(uniqueKeysWithValues: file.results.map { ($0.id, $0) }), generated: day)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        let dest = URL(fileURLWithPath: args.dropFirst(2).first ?? "Sources/SkyCore/Resources/ed_systems.json")
        try enc.encode(map).write(to: dest)
        let viaPos = map.systems.values.filter { $0.via == "position" }.count
        print("\(map.systems.count) of \(catalog.stars.count) matched (\(viaPos) by position) → \(dest.path)"); exit(0)
    }
    let map: EDSystemMap
    if mode == "--api" {
        map = try await EDSystemMap.build(catalog: catalog, client: EDSMClient(limiter: nil), generated: day) { log("batch \($0)/\($1)") }
    } else {
        let (perStar, unique) = EDSystemMap.candidateNames(catalog: catalog)
        var scanner = DumpScanner(wanted: Set(unique.map { $0.lowercased() }))
        log("scanning dump from stdin for \(unique.count) candidate names…")
        var lastReport = 0
        while true {
            let chunk = FileHandle.standardInput.readData(ofLength: 8 << 20)
            if chunk.isEmpty { break }
            scanner.feed(chunk)
            if scanner.linesSeen - lastReport >= 10_000_000 { lastReport = scanner.linesSeen; log("\(scanner.linesSeen / 1_000_000)M systems, \(scanner.found.count) name hits") }
        }
        scanner.finish()
        log("done: \(scanner.linesSeen) systems, \(scanner.found.count) name hits")
        map = EDSystemMap.assemble(perStar: perStar, found: scanner.found, generated: day)
    }
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
    try enc.encode(map).write(to: out)
    print("\(map.systems.count) of \(catalog.stars.count) catalog stars have an ED system → \(out.path)")
} catch {
    log("failed: \(error)"); exit(1)
}
