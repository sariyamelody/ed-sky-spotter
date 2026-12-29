import SwiftUI
import SkyCore

@main
struct SkySpotterApp: App {
    @StateObject private var tracker = TargetTracker()
    @StateObject private var pointer = SkyPointer()
    @StateObject private var camera = CameraModel()
    @StateObject private var sim = SimulatedSky()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tracker)
                .environmentObject(pointer)
                .environmentObject(camera)
                .environmentObject(sim)
                .preferredColorScheme(.dark)
                .onAppear {
                    pointer.attach(tracker)
                    sim.attach(tracker: tracker, pointer: pointer)
                    if ProcessInfo.processInfo.arguments.contains("-simulate") { sim.tonight(); sim.isOn = true }
                    pointer.start()
                    if !ProcessInfo.processInfo.arguments.contains("-simulate") { camera.start() }
                    if ProcessInfo.processInfo.arguments.contains("-showsky") { tracker.showSky = true }
                    UIApplication.shared.isIdleTimerDisabled = true
                }
        }
    }
}
