import Foundation

enum Designations {
    static let greek: [String: (name: String, symbol: String)] = [
        "Alp": ("Alpha", "α"), "Bet": ("Beta", "β"), "Gam": ("Gamma", "γ"), "Del": ("Delta", "δ"),
        "Eps": ("Epsilon", "ε"), "Zet": ("Zeta", "ζ"), "Eta": ("Eta", "η"), "The": ("Theta", "θ"),
        "Iot": ("Iota", "ι"), "Kap": ("Kappa", "κ"), "Lam": ("Lambda", "λ"), "Mu": ("Mu", "μ"),
        "Nu": ("Nu", "ν"), "Xi": ("Xi", "ξ"), "Omi": ("Omicron", "ο"), "Pi": ("Pi", "π"),
        "Rho": ("Rho", "ρ"), "Sig": ("Sigma", "σ"), "Tau": ("Tau", "τ"), "Ups": ("Upsilon", "υ"),
        "Phi": ("Phi", "φ"), "Chi": ("Chi", "χ"), "Psi": ("Psi", "ψ"), "Ome": ("Omega", "ω"),
    ]

    static let genitive: [String: String] = [
        "And": "Andromedae", "Ant": "Antliae", "Aps": "Apodis", "Aql": "Aquilae", "Aqr": "Aquarii", "Ara": "Arae",
        "Ari": "Arietis", "Aur": "Aurigae", "Boo": "Bootis", "CMa": "Canis Majoris", "CMi": "Canis Minoris",
        "CVn": "Canum Venaticorum", "Cae": "Caeli", "Cam": "Camelopardalis", "Cap": "Capricorni", "Car": "Carinae",
        "Cas": "Cassiopeiae", "Cen": "Centauri", "Cep": "Cephei", "Cet": "Ceti", "Cha": "Chamaeleontis",
        "Cir": "Circini", "Cnc": "Cancri", "Col": "Columbae", "Com": "Comae Berenices", "CrA": "Coronae Australis",
        "CrB": "Coronae Borealis", "Crt": "Crateris", "Cru": "Crucis", "Crv": "Corvi", "Cyg": "Cygni",
        "Del": "Delphini", "Dor": "Doradus", "Dra": "Draconis", "Equ": "Equulei", "Eri": "Eridani", "For": "Fornacis",
        "Gem": "Geminorum", "Gru": "Gruis", "Her": "Herculis", "Hor": "Horologii", "Hya": "Hydrae", "Hyi": "Hydri",
        "Ind": "Indi", "LMi": "Leonis Minoris", "Lac": "Lacertae", "Leo": "Leonis", "Lep": "Leporis", "Lib": "Librae",
        "Lup": "Lupi", "Lyn": "Lyncis", "Lyr": "Lyrae", "Men": "Mensae", "Mic": "Microscopii", "Mon": "Monocerotis",
        "Mus": "Muscae", "Nor": "Normae", "Oct": "Octantis", "Oph": "Ophiuchi", "Ori": "Orionis", "Pav": "Pavonis",
        "Peg": "Pegasi", "Per": "Persei", "Phe": "Phoenicis", "Pic": "Pictoris", "PsA": "Piscis Austrini",
        "Psc": "Piscium", "Pup": "Puppis", "Pyx": "Pyxidis", "Ret": "Reticuli", "Scl": "Sculptoris", "Sco": "Scorpii",
        "Sct": "Scuti", "Ser": "Serpentis", "Sex": "Sextantis", "Sge": "Sagittae", "Sgr": "Sagittarii",
        "Tau": "Tauri", "Tel": "Telescopii", "TrA": "Trianguli Australis", "Tri": "Trianguli", "Tuc": "Tucanae",
        "UMa": "Ursae Majoris", "UMi": "Ursae Minoris", "Vel": "Velorum", "Vir": "Virginis", "Vol": "Volantis",
        "Vul": "Vulpeculae",
    ]

    /// ED spells a few genitives differently from the IAU list (found by comparing against the dump).
    static let genitiveAlternates: [String: [String]] = ["CrA": ["Coronae Austrinae"]]

    static func genitives(_ c: String) -> [String] { genitive[c].map { [$0] + (genitiveAlternates[c] ?? []) } ?? [] }

    /// "Alp" → ("Alpha", nil); "Pi-1" → ("Pi", "1").
    static func splitBayer(_ raw: String) -> (letter: (name: String, symbol: String), index: String?)? {
        let parts = raw.split(separator: "-", maxSplits: 1).map(String.init)
        guard let g = greek[parts[0]] else { return nil }
        return (g, parts.count > 1 ? parts[1] : nil)
    }

    /// Display form, e.g. "α Centauri" / "π1 Orionis".
    static func bayerName(_ s: Star) -> String? {
        guard let b = s.bayer, let c = s.constellation, let gen = genitive[c], let (g, idx) = splitBayer(b) else { return nil }
        return "\(g.symbol)\(idx ?? "") \(gen)"
    }
}

public enum SystemNames {
    /// Likely Elite: Dangerous system names for a real star, most specific first.
    /// ED names its real-star systems inconsistently (proper names, Bayer/Flamsteed, Gliese, HIP…).
    public static func candidates(for s: Star) -> [String] {
        var out: [String] = []
        func add(_ n: String?) { if let n, !n.isEmpty, !out.contains(n) { out.append(n) } }

        add(s.proper)
        let gens = s.constellation.map(Designations.genitives) ?? []
        if let b = s.bayer, let (g, idx) = Designations.splitBayer(b) {
            for gen in gens {
                if let idx { add("\(g.name)\(idx) \(gen)"); add("\(g.name)-\(idx) \(gen)"); add("\(g.name) \(idx) \(gen)") }
                add("\(g.name) \(gen)")
                // ED's usual style for stars with both designations: "44 Zeta Persei", "10 Omega-2 Scorpii".
                if let f = s.flamsteed {
                    if let idx { add("\(f) \(g.name)-\(idx) \(gen)"); add("\(f) \(g.name)\(idx) \(gen)") }
                    add("\(f) \(g.name) \(gen)")
                }
            }
        }
        if let f = s.flamsteed { for gen in gens { add("\(f) \(gen)") } }
        if let gl = s.gliese {
            let num = gl.split(separator: " ", maxSplits: 1).last.map(String.init) ?? gl
            let digits = String(num.prefix { $0.isNumber || $0 == "." })   // "551", "244" from "244A"
            if gl.hasPrefix("Gl") { add("Gliese \(digits)"); add("GJ \(digits)") } else { add(gl) }
        }
        if let hip = s.hip { add("HIP \(hip)") }
        if let hd = s.hd { add("HD \(hd)") }
        if let hr = s.hr { add("HR \(hr)") }
        return out
    }
}

public enum Inara {
    /// Inara's search URL redirects straight to the system page when the name matches exactly.
    public static func systemURL(name: String) -> URL {
        var c = URLComponents(string: "https://inara.cz/elite/starsystem/")!
        c.queryItems = [URLQueryItem(name: "search", value: name)]
        return c.url!
    }
}
