import SwiftUI
import SkyCore

@main
struct SkySpotterApp: App {
    @StateObject private var tracker = TargetTracker()
    @StateObject private var pointer = SkyPointer()
    @StateObject private var camera = CameraModel()
    @StateObject private var sim = SimulatedSky()
    @StateObject private var log = SessionLog()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tracker)
                .environmentObject(pointer)
                .environmentObject(camera)
                .environmentObject(sim)
                .preferredColorScheme(.dark)
                .onReceive(tracker.$headingCorrection.dropFirst()) { UserDefaults.standard.set($0, forKey: "headingCorrection") }
                .onAppear {
                    pointer.attach(tracker)
                    sim.attach(tracker: tracker, pointer: pointer)
                    if ProcessInfo.processInfo.arguments.contains("-simulate") {
                        sim.tonight(); sim.isOn = true
                        // e.g. -simAlt 20 -simAz 80 to start the simulated phone pointing somewhere
                        let d = UserDefaults.standard
                        if d.object(forKey: "simAlt") != nil { sim.alt = d.double(forKey: "simAlt") }
                        if d.object(forKey: "simAz") != nil { sim.az = d.double(forKey: "simAz") }
                    }
                    pointer.start()
                    if !ProcessInfo.processInfo.arguments.contains("-simulate") { camera.start() }
                    log.start(tracker: tracker, pointer: pointer, camera: camera, sim: sim)
                    let saved = UserDefaults.standard.double(forKey: "headingCorrection")
                    if saved != 0 { tracker.setHeadingCorrection(saved) }
                    UIApplication.shared.isIdleTimerDisabled = true
                }
        }
    }
}
