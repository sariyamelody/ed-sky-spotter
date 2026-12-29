import Foundation

public struct SystemInfo: Equatable, Codable {
    public struct Population: Equatable, Codable {
        public var population: Int?
        public var allegiance: String?, government: String?, faction: String?, factionState: String?
        public var security: String?, economy: String?, secondEconomy: String?
    }
    /// From Spansh (EDSM doesn't carry Powerplay).
    public struct Powerplay: Equatable, Codable {
        public var controllingPower: String?
        public var powers: [String]           // every power with a presence in the system
        public var state: String?             // Stronghold / Fortified / Exploited / Contested…
        public var controlProgress: Double?   // 0…1
        public var reinforcement: Int?, undermining: Int?
        public var updatedAt: String?
        public var isInPowerplay: Bool { state != nil || controllingPower != nil }
    }
    public struct Station: Equatable, Codable { public var name: String, type: String, distanceToArrival: Double? }

    public var name: String
    public var id: Int?
    public var id64: Int?
    public var position: EDPosition?
    public var requiresPermit: Bool
    public var permitName: String?
    public var primaryStarType: String?
    public var primaryStarScoopable: Bool?
    public var info: Population?
    public var stations: [Station]?   // nil = unknown
    public var powerplay: Powerplay?  // nil = unknown (Spansh unreachable); Powerplay.state nil = none
    public var bodyCount: Int?

    public var inaraURL: URL { Inara.systemURL(name: name) }
    public var edsmURL: URL {
        var c = URLComponents(string: "https://www.edsm.net/en/system")!
        // Same shape as the `url` fields EDSM returns itself: /en/system/id/<id>/name/<name>
        if let id { c.percentEncodedPath += "/id/\(id)/name/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name) }
        return c.url!
    }
}

public enum LookupResult: Equatable {
    case found(SystemInfo)
    /// No ED system by any plausible name; carries where the star would sit and the names tried.
    case notInGame(triedNames: [String], expectedPosition: EDPosition?)
}

public enum EDSMError: LocalizedError {
    case rateLimited(retryAfter: TimeInterval?)
    case localBudget(retryIn: TimeInterval)
    case http(Int)
    public var errorDescription: String? {
        switch self {
        case .rateLimited(let r): return "EDSM asked us to slow down" + (r.map { " — try again in \(Int($0 / 60) + 1) min" } ?? "")
        case .http(let c): return c == 414 ? "EDSM rejected the request (URL too long)" : "EDSM returned HTTP \(c)"
        case .localBudget(let r): return "Lookup limit reached to go easy on EDSM — try again in \(Int(r / 60) + 1) min"
        }
    }
}

/// Client-side cap on EDSM requests (EDSM documents ~360/hour; we stay well under) plus 429 back-off.
public final class RequestLimiter: @unchecked Sendable {
    public static let shared = RequestLimiter(maxPerHour: 120)
    private let lock = NSLock()
    private let maxPerHour: Int
    private var stamps: [Date] = []
    private var blockedUntil = Date.distantPast
    private let now: @Sendable () -> Date

    public init(maxPerHour: Int, now: @escaping @Sendable () -> Date = { Date() }) { self.maxPerHour = maxPerHour; self.now = now }

    public func acquire() throws {
        lock.lock(); defer { lock.unlock() }
        let t = now()
        if blockedUntil > t { throw EDSMError.localBudget(retryIn: blockedUntil.timeIntervalSince(t)) }
        stamps.removeAll { t.timeIntervalSince($0) > 3600 }
        if stamps.count >= maxPerHour { throw EDSMError.localBudget(retryIn: 3600 - t.timeIntervalSince(stamps[0])) }
        stamps.append(t)
    }
    public func backOff(seconds: TimeInterval) { lock.lock(); blockedUntil = now().addingTimeInterval(seconds); lock.unlock() }
}

public struct EDSMClient {
    public typealias Fetch = @Sendable (URL) async throws -> Data
    let fetch: Fetch
    let limiter: RequestLimiter?

    public init(fetch: @escaping Fetch = EDSMClient.liveFetch, limiter: RequestLimiter? = .shared) {
        self.fetch = fetch; self.limiter = limiter
    }

    func get(_ url: URL) async throws -> Data {
        try limiter?.acquire()
        do { return try await fetch(url) }
        catch EDSMError.rateLimited(let r) { limiter?.backOff(seconds: r ?? 600); throw EDSMError.rateLimited(retryAfter: r) }
    }

    public static let liveFetch: Fetch = { url in
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("ED-Sky-Spotter/1.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse {
            if h.statusCode == 429 { throw EDSMError.rateLimited(retryAfter: h.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)) }
            if !(200..<300).contains(h.statusCode) { throw EDSMError.http(h.statusCode) }
        }
        return data
    }

    // MARK: Resolve + detail

    public func lookup(_ star: Star) async throws -> LookupResult {
        let names = SystemNames.candidates(for: star)
        let expected = star.edPosition
        guard let hit = try await resolve(names: names, expected: expected) else {
            return .notInGame(triedNames: names, expectedPosition: expected)
        }
        return .found(try await details(name: hit))
    }

    /// Existing systems among `names` (one request; EDSM accepts at least 200 names per call).
    public func systems(named names: [String]) async throws -> [EDSystemRef] {
        guard !names.isEmpty else { return [] }
        var c = URLComponents(string: "https://www.edsm.net/api-v1/systems")!
        c.queryItems = names.map { URLQueryItem(name: "systemName[]", value: $0) } +
            [URLQueryItem(name: "showCoordinates", value: "1"), URLQueryItem(name: "showId", value: "1")]
        let rows = try JSONDecoder().decode([Row].self, from: try await get(c.url!))
        return rows.compactMap { r in r.coords.map { EDSystemRef(name: r.name, id: r.id, id64: r.id64, x: $0.x, y: $0.y, z: $0.z) } }
    }

    /// One batched request for all candidate names; first candidate that exists *and* sits where the real star does wins.
    func resolve(names: [String], expected: EDPosition?) async throws -> String? {
        guard !names.isEmpty else { return nil }
        var c = URLComponents(string: "https://www.edsm.net/api-v1/systems")!
        c.queryItems = names.map { URLQueryItem(name: "systemName[]", value: $0) } + [URLQueryItem(name: "showCoordinates", value: "1")]
        let rows = try JSONDecoder().decode([Row].self, from: try await get(c.url!))
        let byName = Dictionary(rows.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for n in names {
            guard let r = byName[n.lowercased()] else { continue }
            if let e = expected, let p = r.coords?.position, !Self.plausible(p, expected: e) { continue }
            return r.name
        }
        return nil
    }

    /// ED positions of real stars track the real ones closely (Rigel 860 ly vs 861 ly); allow 15 % or 10 ly slack.
    public static func plausible(_ p: EDPosition, expected e: EDPosition) -> Bool {
        p.distance(to: e) <= max(10, 0.15 * e.distanceFromSol)
    }

    public func details(name: String, id64 hintID64: Int? = nil) async throws -> SystemInfo {
        async let sys = fetchSystem(name)
        async let sta = try? fetchStations(name)
        async let bod = try? fetchBodyCount(name)
        var info = try await sys
        let id64 = hintID64 ?? info.id64
        async let pp = id64 != nil ? (try? fetchPowerplay(id64: id64!)) : nil
        info.stations = await sta
        info.bodyCount = await bod ?? nil
        info.powerplay = await pp ?? nil
        return info
    }

    func fetchSystem(_ name: String) async throws -> SystemInfo {
        var c = URLComponents(string: "https://www.edsm.net/api-v1/system")!
        c.queryItems = [("systemName", name), ("showId", "1"), ("showCoordinates", "1"), ("showPermit", "1"),
                        ("showInformation", "1"), ("showPrimaryStar", "1")].map { URLQueryItem(name: $0, value: $1) }
        let r = try JSONDecoder().decode(SystemResponse.self, from: try await get(c.url!))
        return SystemInfo(name: r.name, id: r.id, id64: r.id64, position: r.coords?.position, requiresPermit: r.requirePermit ?? false,
                          permitName: r.permitName, primaryStarType: r.primaryStar?.type,
                          primaryStarScoopable: r.primaryStar?.isScoopable, info: r.information)
    }

    func fetchStations(_ name: String) async throws -> [SystemInfo.Station] {
        var c = URLComponents(string: "https://www.edsm.net/api-system-v1/stations")!
        c.queryItems = [URLQueryItem(name: "systemName", value: name)]
        let r = try JSONDecoder().decode(StationsResponse.self, from: try await get(c.url!))
        return (r.stations ?? []).map { .init(name: $0.name, type: $0.type ?? "Unknown", distanceToArrival: $0.distanceToArrival) }
    }

    func fetchPowerplay(id64: Int) async throws -> SystemInfo.Powerplay {
        let url = URL(string: "https://spansh.co.uk/api/system/\(id64)")!
        let r = try JSONDecoder().decode(SpanshResponse.self, from: try await get(url)).record
        return .init(controllingPower: r.controlling_power, powers: r.power ?? [], state: r.power_state,
                     controlProgress: r.power_state_control_progress, reinforcement: r.power_state_reinforcement,
                     undermining: r.power_state_undermining, updatedAt: r.updated_at)
    }

    func fetchBodyCount(_ name: String) async throws -> Int? {
        var c = URLComponents(string: "https://www.edsm.net/api-system-v1/bodies")!
        c.queryItems = [URLQueryItem(name: "systemName", value: name)]
        return try JSONDecoder().decode(BodiesResponse.self, from: try await get(c.url!)).bodyCount
    }

    // MARK: Wire types (EDSM returns `[]` for "not found" and for empty objects, so decoding is lenient)

    struct Coords: Decodable {
        let x: Double, y: Double, z: Double
        var position: EDPosition { .init(x: x, y: y, z: z) }
    }
    struct Row: Decodable { let name: String; let id: Int?; let id64: Int?; let coords: Coords? }
    struct SystemResponse: Decodable {
        let name: String
        let id: Int?
        let id64: Int?
        let coords: Coords?
        let requirePermit: Bool?
        let permitName: String?
        let information: SystemInfo.Population?
        let primaryStar: Star?
        struct Star: Decodable { let type: String?; let isScoopable: Bool? }
        enum CodingKeys: String, CodingKey { case name, id, id64, coords, requirePermit, permitName, information, primaryStar }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            id = try? c.decodeIfPresent(Int.self, forKey: .id)
            id64 = try? c.decodeIfPresent(Int.self, forKey: .id64)
            coords = try? c.decodeIfPresent(Coords.self, forKey: .coords)
            requirePermit = try? c.decodeIfPresent(Bool.self, forKey: .requirePermit)
            permitName = try? c.decodeIfPresent(String.self, forKey: .permitName)
            information = try? c.decodeIfPresent(SystemInfo.Population.self, forKey: .information)   // `[]` when unpopulated
            primaryStar = try? c.decodeIfPresent(Star.self, forKey: .primaryStar)
        }
    }
    struct StationsResponse: Decodable {
        let stations: [S]?
        struct S: Decodable { let name: String; let type: String?; let distanceToArrival: Double? }
    }
    struct BodiesResponse: Decodable { let bodyCount: Int? }
    struct SpanshResponse: Decodable {
        let record: Rec
        struct Rec: Decodable {
            let controlling_power: String?, power: [String]?, power_state: String?
            let power_state_control_progress: Double?, power_state_reinforcement: Int?, power_state_undermining: Int?
            let updated_at: String?
        }
    }
}

extension SystemInfo.Population {
    enum CodingKeys: String, CodingKey { case population, allegiance, government, faction, factionState, security, economy, secondEconomy }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String? { try? c.decodeIfPresent(String.self, forKey: k) }
        self.init(population: try? c.decodeIfPresent(Int.self, forKey: .population), allegiance: s(.allegiance),
                  government: s(.government), faction: s(.faction), factionState: s(.factionState),
                  security: s(.security), economy: s(.economy), secondEconomy: s(.secondEconomy))
    }
}
