import Foundation

/// A system you want to find in the sky. Its direction is seen from Sol (we're on Earth), so it's just a bearing.
public struct GuideTarget: Equatable {
    public let name: String
    public let position: EDPosition
    public let direction: Vec3        // J2000 unit vector
    public var distanceLy: Double { position.distanceFromSol }

    /// nil for Sol itself, which has no direction.
    public init?(name: String, position: EDPosition) {
        guard let d = EDCoordinates.direction(to: position) else { return nil }
        self.name = name; self.position = position; self.direction = d
    }
}

/// Where the guide target is relative to the camera right now.
public struct GuideState: Equatable {
    public let target: GuideTarget
    /// Degrees between the boresight and the target (0 = dead centre, 180 = directly behind you).
    public let separation: Double
    /// Direction to turn, in degrees clockwise from screen-up.
    public let bearing: Double
    /// Tangent-plane offset (focal-length units) when the target is in front of the camera, else nil.
    public let offset: (x: Double, y: Double)?

    public static func == (a: GuideState, b: GuideState) -> Bool {
        a.target == b.target && a.separation == b.separation && a.bearing == b.bearing
    }

    public func isOnTarget(within radius: Double) -> Bool { separation <= radius }

    public init(target: GuideTarget, camera v: Vec3) {
        self.target = target
        separation = atan2((v.x * v.x + v.y * v.y).squareRoot(), -v.z) * 180 / .pi
        var b = atan2(v.x, v.y) * 180 / .pi
        if (v.x * v.x + v.y * v.y).squareRoot() < 1e-9 { b = 0 }       // dead ahead or dead behind: arbitrary
        bearing = b
        offset = v.z < -1e-6 ? (v.x / -v.z, v.y / -v.z) : nil
    }
}

public enum GuideStatus: Equatable {
    case idle
    case searching
    case active
    case failed(String)
}
