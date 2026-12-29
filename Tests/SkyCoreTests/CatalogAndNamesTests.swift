import Testing
import Foundation
@testable import SkyCore

@Suite struct CatalogAndNamesTests {
    static let catalog = try! StarCatalog.loadBundled()
    func star(_ name: String) -> Star { Self.catalog.stars.first { $0.proper == name }! }

    @Test func testCatalogLoads() {
        gt(Self.catalog.stars.count, 8000)
        eq(star("Sirius").hip, 32349)
    }

    @Test func testNearestFindsStarAtItsOwnPosition() {
        for n in ["Sirius", "Vega", "Betelgeuse", "Polaris"] {
            let s = star(n)
            eq(Self.catalog.nearest(to: s.direction).first?.star.proper, n)
        }
    }

    @Test func testBrightStarBeatsFaintStarSlightlyCloser() {
        let rigel = star("Rigel")
        let off = Astro.unit(raDeg: rigel.raDeg + 1.2 / cos(rad(rigel.decDeg)), decDeg: rigel.decDeg)   // ~1.2° away
        eq(Self.catalog.nearest(to: off).first?.star.proper, "Rigel")
    }

    @Test func testEDCoordinatesMatchEDSM() {
        // Positions fetched from EDSM on 2026-12-02.
        let expected: [(String, EDPosition)] = [
            ("Sirius", .init(x: 6.25, y: -1.28125, z: -5.75)),
            ("Procyon", .init(x: 6.21875, y: 2.65625, z: -9.1875)),
            ("Vega", .init(x: -21.90625, y: 8.125, z: 9)),
            ("Betelgeuse", .init(x: 169.40625, y: -72.5, z: -462.625)),
            ("Rigel", .init(x: 385.78125, y: -360.40625, z: -682.53125)),
        ]
        for (n, ed) in expected {
            let p = star(n).edPosition!
            lt(p.distance(to: ed), max(0.7, 0.02 * ed.distanceFromSol), n)
        }
    }

    @Test func testNameCandidates() {
        let sirius = SystemNames.candidates(for: star("Sirius"))
        eq(Array(sirius.prefix(2)), ["Sirius", "Alpha Canis Majoris"])
        for n in ["9 Canis Majoris", "9 Alpha Canis Majoris", "Gliese 244"] { isTrue(sirius.contains(n), n) }
        let rigil = Self.catalog.stars.first { $0.proper == "Rigil Kentaurus" }!
        isTrue(SystemNames.candidates(for: rigil).contains("Alpha Centauri"))
        let cyg = Self.catalog.stars.first { $0.flamsteed == "61" && $0.constellation == "Cyg" }!
        isTrue(SystemNames.candidates(for: cyg).contains("61 Cygni"))
        eq(star("Sirius").displayName, "Sirius")
        eq(Inara.systemURL(name: "Alpha Centauri").absoluteString, "https://inara.cz/elite/starsystem/?search=Alpha%20Centauri")
    }

    @Test func realStarFactsAreAvailable() {
        let s = star("Sirius")
        eq(s.temperatureK ?? 0, 9900, accuracy: 700)
        eq(s.luminosity ?? 0, 22.8, accuracy: 1)
        eq(s.spectralClassName, "A — white")
        eq(star("Betelgeuse").spectralClassName, "M — red")
    }

    @Test func dumpScannerFindsWantedSystemsAcrossChunkBoundaries() {
        let dump = """
        [
            {"name":"Sirius","coords":{"x":6.25,"y":-1.28125,"z":-5.75},"id":19974,"id64":1,"date":"2020-01-01 00:00:00"},
            {"name":"Phau Aoc AA-A f4","coords":{"x":1,"y":2,"z":3},"id":2,"id64":2,"date":"2020-01-01 00:00:00"},
            {"name":"Barnard's Star","coords":{"x":-3.03125,"y":1.375,"z":4.9375},"id":3,"id64":3,"date":"2020-01-01 00:00:00"},
            {"id":8713,"id64":663329196387,"name":"Sol","coords":{"x":0,"y":0,"z":0},"date":"2015-05-12 15:29:33"},
            {"name":"Odd \\"Quote","coords":{"x":1,"y":2,"z":3},"id":4,"id64":4,"date":"x"}
        ]
        """
        let data = Data(dump.utf8)
        for chunkSize in [7, 64, 1000] {
            var sc = DumpScanner(wanted: ["sirius", "sol", "barnard's star", "odd \\\"quote"])
            var i = 0
            while i < data.count { sc.feed(data.subdata(in: i..<min(i + chunkSize, data.count))); i += chunkSize }
            sc.finish()
            eq(Set(sc.found.keys), ["sirius", "sol", "barnard's star"], "chunk \(chunkSize)")
            eq(sc.found["sirius"]?.id, 19974); eq(sc.found["sol"]?.id64, 663329196387); eq(sc.found["barnard's star"]?.z ?? 0, 4.9375, accuracy: 1e-9)
        }
    }

    @Test func mapAssemblyRejectsNameHitsInTheWrongPlace() {
        let sirius = star("Sirius")
        let good = EDSystemRef(name: "Sirius", id: 1, x: 6.25, y: -1.28, z: -5.75)
        let bad = EDSystemRef(name: "Sirius", id: 1, x: 900, y: 0, z: 0)
        let per = [(sirius, SystemNames.candidates(for: sirius))]
        eq(EDSystemMap.assemble(perStar: per, found: ["sirius": good], generated: "t").systems.count, 1)
        eq(EDSystemMap.assemble(perStar: per, found: ["sirius": bad], generated: "t").systems.count, 0)
    }

    @Test func bundledOfflineMapResolvesFamousStarsAndPositionsAgree() {
        let map = EDSystemMap.loadBundled()
        isTrue(map.systems.count > 5000, "map has \(map.systems.count)")
        eq(map.system(for: star("Sirius"))?.name, "Sirius")
        eq(map.system(for: star("Sirius"))?.id64, 121569805492)
        eq(map.system(for: star("Rigil Kentaurus"))?.name, "Alpha Centauri")
        isTrue(map.systems.count > 8000, "position matching should lift the map past 8,000 stars")
        for (id, ref) in map.systems where ref.via != "direction" {   // name and position matches sit where the real star does (direction matches differ in distance by design)
            let s = Self.catalog.stars.first { String($0.id) == id }!
            if let e = s.edPosition { isTrue(EDSMClient.plausible(ref.position, expected: e), "\(s.displayName) → \(ref.name)") }
        }
    }
}
