import Foundation

/// Persists EDSM system details so revisiting a star (even after relaunch) costs no requests.
public protocol DetailsStore: AnyObject {
    func load(_ systemName: String) -> SystemInfo?
    func save(_ info: SystemInfo)
}

public final class MemoryDetailsStore: DetailsStore {
    private var items: [String: SystemInfo] = [:]
    public init() {}
    public func load(_ n: String) -> SystemInfo? { items[n.lowercased()] }
    public func save(_ i: SystemInfo) { items[i.name.lowercased()] = i }
}

public final class FileDetailsStore: DetailsStore, @unchecked Sendable {
    struct Entry: Codable { var saved: Date; var info: SystemInfo }
    private let url: URL, ttl: TimeInterval, now: () -> Date
    private let lock = NSLock()
    private var items: [String: Entry]

    public init(url: URL, ttl: TimeInterval = 24 * 3600, now: @escaping () -> Date = { Date() }) {
        self.url = url; self.ttl = ttl; self.now = now
        items = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
    }

    public static func standard() -> FileDetailsStore {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return FileDetailsStore(url: dir.appendingPathComponent("edsm-details.json"))
    }

    public func load(_ name: String) -> SystemInfo? {
        lock.lock(); defer { lock.unlock() }
        guard let e = items[name.lowercased()], now().timeIntervalSince(e.saved) < ttl else { return nil }
        return e.info
    }

    public func save(_ info: SystemInfo) {
        lock.lock(); defer { lock.unlock() }
        items[info.name.lowercased()] = Entry(saved: now(), info: info)
        items = items.filter { now().timeIntervalSince($0.value.saved) < ttl }
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: .atomic) }
    }
}
