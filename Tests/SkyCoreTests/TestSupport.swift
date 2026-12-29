import Foundation
@testable import SkyCore

enum TestSupport {
    /// Row-major reference→device rotation for a phone whose back camera points at (alt, az), top edge up.
    static func rotation(alt: Double, az: Double) -> [Double] { Pointing.rotation(alt: alt, az: az) }
}
