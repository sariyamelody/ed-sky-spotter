import Foundation

/// Rotation helpers (3×3, row-major) for the compass calibration.
public enum Calibration {
    /// How far from the top edge's direction a calibration target may be, in degrees.
    public static let searchRadius = 8.0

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
