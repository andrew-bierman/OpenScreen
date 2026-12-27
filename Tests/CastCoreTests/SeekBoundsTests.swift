import XCTest
@testable import CastCore

final class SeekBoundsTests: XCTestCase {
    func testUsableDurationGivesRangeFromZero() {
        XCTAssertEqual(SeekBounds.range(duration: 90), 0...90)
    }

    func testMissingOrUnusableDurationGivesNoRange() {
        // A range with a negative or NaN upper bound traps in Slider, so none must be produced.
        XCTAssertNil(SeekBounds.range(duration: nil))
        XCTAssertNil(SeekBounds.range(duration: 0))
        XCTAssertNil(SeekBounds.range(duration: -5))
        XCTAssertNil(SeekBounds.range(duration: .nan))
        XCTAssertNil(SeekBounds.range(duration: .infinity))
    }

    func testPositionFromALongerItemIsClampedToTheCurrentOne() {
        XCTAssertEqual(SeekBounds.clamped(500, duration: 120), 120)
        XCTAssertEqual(SeekBounds.clamped(45, duration: 120), 45)
    }

    func testInvalidPositionBecomesZero() {
        XCTAssertEqual(SeekBounds.clamped(-3, duration: 120), 0)
        XCTAssertEqual(SeekBounds.clamped(.nan, duration: 120), 0)
        XCTAssertEqual(SeekBounds.clamped(.infinity, duration: 120), 0)
    }

    func testUnknownDurationKeepsAValidPosition() {
        XCTAssertEqual(SeekBounds.clamped(30, duration: nil), 30)
    }
}
