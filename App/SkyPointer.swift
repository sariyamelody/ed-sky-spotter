import Foundation
import CoreMotion
import CoreLocation
import SkyCore

/// Feeds the tracker with the phone's true-north-referenced attitude plus the user's position.
@MainActor
final class SkyPointer: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var problem: String?

    private let motion = CMMotionManager()
    private let locationManager = CLLocationManager()
    /// True while the simulator drives the tracker; real sensor samples are ignored.
    var simulating = false
    /// For the session log; plain properties so 30 Hz updates don't redraw the UI.
    private(set) var compassAccuracy = "unknown"
    private(set) var heading: Double = -1
    private(set) var samples = 0
    private weak var tracker: TargetTracker?

    func attach(_ tracker: TargetTracker) { self.tracker = tracker }

    func start() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer   // a few km is plenty for star pointing
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()

        guard motion.isDeviceMotionAvailable else { problem = "This device has no motion sensors."; return }
        guard CMMotionManager.availableAttitudeReferenceFrames().contains(.xTrueNorthZVertical) else {
            problem = "True-north heading isn't available (needs Location + compass)."; return
        }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(using: .xTrueNorthZVertical, to: .main) { [weak self] dm, _ in
            guard let dm else { return }
            let heading = dm.heading
            let accuracy: String = switch dm.magneticField.accuracy {
            case .high: "high"
            case .medium: "medium"
            case .low: "low"
            default: "uncalibrated"
            }
            let r = dm.attitude.rotationMatrix
            let raw = [r.m11, r.m12, r.m13, r.m21, r.m22, r.m23, r.m31, r.m32, r.m33]
            // Self-check the matrix convention against measured gravity (see Pointing.normalized).
            let m = Pointing.normalized(rotation: raw, gravity: (dm.gravity.x, dm.gravity.y, dm.gravity.z))
            Task { @MainActor in
                guard let self else { return }
                self.samples += 1; self.heading = heading; self.compassAccuracy = accuracy
                self.handle(rotation: m)
            }
        }
    }

    private func handle(rotation: [Double]) {
        guard !simulating, let c = location?.coordinate else { return }
        tracker?.update(rotation: rotation, latitude: c.latitude, longitude: c.longitude)
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.location = l; self.problem = nil }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            if s == .denied || s == .restricted { self.problem = "Location is off — Settings › Privacy › Location Services. It's needed for true north and sidereal time." }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if self.location == nil { self.problem = "Waiting for location…" } }
    }
}
