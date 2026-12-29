import Foundation

/// Rotation helpers (3×3, row-major) for the compass calibration.
public enum Calibration {
    /// How far from the top edge's direction a calibration target may be, in degrees.
    public static let searchRadius = 8.0
    /// Highest a calibration target may be. A sideways sighting miss of x degrees becomes x / cos(altitude)
    /// degrees of azimuth: 1.4× at 45°, 2.4× at 65° (where Capella gave a 13.7° reading that photos disproved).
    public static let maxTargetAltitude = 45.0
    /// The sighting is rejected when the edge's tilt misses the target's altitude by more than this. Tilt comes from
    /// gravity and is accurate, so a tilt miss means the eye wasn't on the target, and the azimuth is off too.
    public static let maxTiltMiss = 1.5

    /// The compass error a snapshot shows. `rotation` is the raw sensor attitude when the picture was taken;
    /// `centerOffset` is where, in the chart predicted from that attitude (focal lengths, +x right, +y up), the
    /// picture's real centre lies. Positive `compass` means the compass reads east of true; `tilt` is how far the
    /// sensors' altitude was off, which should be small.
    public static func headingError(rotation m: [Double], centerOffset p: (x: Double, y: Double)) -> (compass: Double, tilt: Double) {
        // Device → world is the transpose of the sensor's world → device matrix (north, west, up).
        func world(_ v: (Double, Double, Double)) -> (alt: Double, az: Double) {
            let n = m[0] * v.0 + m[3] * v.1 + m[6] * v.2, w = m[1] * v.0 + m[4] * v.1 + m[7] * v.2, u = m[2] * v.0 + m[5] * v.1 + m[8] * v.2
            let len = (n * n + w * w + u * u).squareRoot()
            return (asin(max(-1, min(1, u / len))) * 180 / .pi, atan2(-w, n) * 180 / .pi)
        }
        let sensed = world((0, 0, -1)), real = world((p.x, p.y, -1))   // the camera looks along device −z
        var d = (sensed.az - real.az).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        return (d, sensed.alt - real.alt)
    }

    static func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        (0..<9).map { i in let r = i / 3, c = i % 3; return a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c] }
    }

    /// Turns north/west/up vectors `degrees` further east in azimuth. Right-multiplying a sensor attitude by
    /// `heading(d)` removes a compass that reads `d` degrees east of true.
    static func heading(_ degrees: Double) -> [Double] {
        let c = cos(degrees * .pi / 180), s = sin(degrees * .pi / 180)
        return [c, s, 0, -s, c, 0, 0, 0, 1]
    }
}
