import UIKit
import Combine
import SkyCore

/// Plain-text log of each run in Documents/logs, for reading after a night outside
/// (`xcrun devicectl device copy from --domain-type appDataContainer --source Documents/logs ...`).
/// Events (lock, selection, settings, lookups) are written as they happen; a status line every 5 s.
@MainActor
final class SessionLog: ObservableObject {
    private var file: FileHandle?
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?
    private var lastCPU: (time: Double, wall: Date)?
    private var lastSamples = 0

    func start(tracker: TargetTracker, pointer: SkyPointer, camera: CameraModel, sim: SimulatedSky) {
        guard file == nil else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        prune(dir, keep: 30)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = dir.appendingPathComponent("session-\(f.string(from: Date())).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        file = try? FileHandle(forWritingTo: url)
        UIDevice.current.isBatteryMonitoringEnabled = true

        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        write("START build \(build) · iOS \(UIDevice.current.systemVersion) · \(Self.model()) · camera FOV \(String(format: "%.1f", camera.fieldOfView))°")

        // @Published fires before the value is stored, so read state on the next turn of the main queue.
        func on<P: Publisher>(_ p: P, _ line: @escaping () -> String?) where P.Failure == Never {
            p.dropFirst().sink { _ in DispatchQueue.main.async { if let l = line() { self.write(l) } } }.store(in: &bag)
        }
        on(tracker.$isLocked) { tracker.isLocked ? Self.lockLine(tracker) : "UNLOCK" }
        on(tracker.$selected) { tracker.isLocked ? nil : "SELECT \(tracker.selected.map { Self.describe($0, tracker) } ?? "none")" }
        on(tracker.$details) { "DETAILS \(Self.describe(tracker.details))" }
        on(tracker.$guideStatus) { "GUIDE \(tracker.guideStatus) \(tracker.guideTarget?.name ?? "")" }
        on(tracker.$showSky) { "OVERLAY \(tracker.showSky ? "on" : "off")" }
        on(tracker.$calibrationNote) { tracker.calibrationNote.map { String(format: "CALIBRATE %@ · heading correction %.2f°", $0, tracker.headingCorrection) } }
        on(tracker.$skyMagnitudeLimit) { "MAG LIMIT \(tracker.skyMagnitudeLimit)" }
        on(camera.$nightMode) { "NIGHT MODE \(camera.nightMode ? "on" : "off") · \(camera.exposureNote)" }
        on(camera.$exposureNote) { "CAMERA asked \(camera.exposureNote) · got \(camera.liveExposure) · format \(camera.formatLimits)" }
        on(sim.$isOn) { "SIMULATOR \(sim.isOn ? "on" : "off")" }
        on(pointer.$problem) { pointer.problem.map { "PROBLEM \($0)" } }
        on(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { "BACKGROUND" }
        on(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { "FOREGROUND" }
        on(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { "THERMAL \(Self.thermal())" }

        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in self.status(tracker: tracker, pointer: pointer, camera: camera, sim: sim) }
        }
    }

    private func status(tracker: TargetTracker, pointer: SkyPointer, camera: CameraModel, sim: SimulatedSky) {
        var p: [String] = []
        if let a = tracker.aim { p.append(String(format: "aim alt %.1f az %.1f RA %.2fh Dec %.1f", a.alt, a.az, a.ra / 15, a.dec)) }
        if let l = pointer.location {
            p.append(String(format: "loc %.3f,%.3f ±%.0fm", l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy))
        } else { p.append("loc none") }
        p.append(String(format: "compass %@ heading %.1f", pointer.compassAccuracy, pointer.heading))
        let n = pointer.samples; p.append("motion \((n - lastSamples) / 5)/s"); lastSamples = n
        p.append("sel \(tracker.selected.map { Self.describe($0, tracker) } ?? "none")\(tracker.isLocked ? " LOCKED" : "")")
        p.append(String(format: "cal %.2f°", tracker.headingCorrection))
        if let c = tracker.calibrationAim {
            p.append(String(format: "CALIBRATING %@ %.0f%% · edge alt %.1f az %.1f", c.target ?? "no target", c.progress * 100, c.edgeAlt, c.edgeAz))
        }
        p.append("overlay \(tracker.sky.count) stars \(tracker.bodies.map(\.body.rawValue).joined(separator: "+"))")
        if !sim.isOn { p.append("cam \(camera.liveExposure)") } else { p.append("SIM") }
        p.append(cpu())
        let b = UIDevice.current.batteryLevel
        p.append("thermal \(Self.thermal()) battery \(b < 0 ? "?" : String(format: "%.0f%%", b * 100))")
        write("STATUS " + p.joined(separator: " · "))
    }

    /// When you lock with the real star centred in the reticle, the ring's offset from centre is the pointing error.
    private static func lockLine(_ t: TargetTracker) -> String {
        guard let s = t.selected else { return "LOCK none" }
        var line = "LOCK \(describe(s, t))"
        if let m = t.markers.first(where: \.isSelected) {
            line += String(format: " · ring is %.2f° right, %.2f° up of centre (pointing error if the real star was centred)",
                           atan(m.x) * 180 / .pi, atan(m.y) * 180 / .pi)
        }
        if let a = t.aim { line += String(format: " · aim alt %.1f az %.1f", a.alt, a.az) }
        return line
    }

    private static func describe(_ s: Star, _ t: TargetTracker) -> String {
        let sep = t.candidates.first { $0.star.id == s.id }.map { String(format: " %.2f° off", $0.separation) } ?? ""
        return String(format: "%@ (mag %.1f%@)", s.displayName, s.mag, sep)
    }

    private static func describe(_ d: TargetTracker.Details) -> String {
        switch d {
        case .notRequested: "not requested"
        case .loading: "loading"
        case .loaded(let i, let cached): "loaded \(i.name)\(cached ? " (cached)" : "")"
        case .failed(let m): "FAILED \(m)"
        case .notFound: "not found"
        }
    }

    private func cpu() -> String {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        let t = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        defer { lastCPU = (t, Date()) }
        guard let l = lastCPU else { return "cpu ?" }
        return String(format: "cpu %.0f%%", 100 * (t - l.time) / max(Date().timeIntervalSince(l.wall), 0.1))
    }

    private static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "SERIOUS"
        case .critical: "CRITICAL"
        @unknown default: "?"
        }
    }

    private static func model() -> String {
        var u = utsname(); uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private func write(_ line: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        file?.write(Data("\(f.string(from: Date())) \(line)\n".utf8))
    }

    private func prune(_ dir: URL, keep: Int) {
        let logs = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for u in logs.dropLast(keep) { try? FileManager.default.removeItem(at: u) }
    }
}
