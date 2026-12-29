import Testing
import Foundation

// Small assertion shims over Swift Testing (XCTest isn't available with only the Command Line Tools).
func eq<T: Equatable>(_ a: T, _ b: T, _ msg: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(a == b, Comment(rawValue: msg), sourceLocation: sourceLocation)
}
func eq(_ a: Double, _ b: Double, accuracy: Double, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(a - b) <= accuracy, "\(a) vs \(b) (±\(accuracy))", sourceLocation: sourceLocation)
}
func isTrue(_ c: Bool, _ msg: String = "", sourceLocation: SourceLocation = #_sourceLocation) { #expect(c, Comment(rawValue: msg), sourceLocation: sourceLocation) }
func isNil<T>(_ v: T?, sourceLocation: SourceLocation = #_sourceLocation) { #expect(v == nil, sourceLocation: sourceLocation) }
func notNil<T>(_ v: T?, sourceLocation: SourceLocation = #_sourceLocation) { #expect(v != nil, sourceLocation: sourceLocation) }
func lt<T: Comparable>(_ a: T, _ b: T, _ msg: String = "", sourceLocation: SourceLocation = #_sourceLocation) { #expect(a < b, "\(a) !< \(b) \(msg)", sourceLocation: sourceLocation) }
func gt<T: Comparable>(_ a: T, _ b: T, sourceLocation: SourceLocation = #_sourceLocation) { #expect(a > b, "\(a) !> \(b)", sourceLocation: sourceLocation) }
func fail(_ msg: String = "", sourceLocation: SourceLocation = #_sourceLocation) { Issue.record(Comment(rawValue: msg), sourceLocation: sourceLocation) }
func unwrap<T>(_ v: T?, sourceLocation: SourceLocation = #_sourceLocation) throws -> T { try #require(v, sourceLocation: sourceLocation) }
