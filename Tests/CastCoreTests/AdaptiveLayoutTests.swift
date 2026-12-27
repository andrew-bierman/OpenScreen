import XCTest
@testable import CastCore

final class AdaptiveLayoutTests: XCTestCase {
    func testCompactSizeClassNeverSplits() {
        XCTAssertFalse(AdaptiveLayout.usesSideBySide(containerWidth: 1_000, isRegularWidth: false))
    }

    func testNarrowRegularWindowStacks() {
        XCTAssertFalse(AdaptiveLayout.usesSideBySide(containerWidth: 639, isRegularWidth: true))
    }

    func testSplitStartsAtThreshold() {
        XCTAssertTrue(AdaptiveLayout.usesSideBySide(containerWidth: 640, isRegularWidth: true))
        XCTAssertTrue(AdaptiveLayout.usesSideBySide(containerWidth: 1_366, isRegularWidth: true))
    }

    func testSideColumnIsClamped() {
        XCTAssertEqual(AdaptiveLayout.sideColumnWidth(containerWidth: 0), 320)
        XCTAssertEqual(AdaptiveLayout.sideColumnWidth(containerWidth: 640), 320)
        XCTAssertEqual(AdaptiveLayout.sideColumnWidth(containerWidth: 1_000), 330, accuracy: 0.001)
        XCTAssertEqual(AdaptiveLayout.sideColumnWidth(containerWidth: 5_000), 420)
    }

    func testSideColumnNeverExceedsHalfAtSplitThreshold() {
        let width = AdaptiveLayout.sideColumnWidth(containerWidth: AdaptiveLayout.minimumSideBySideWidth)
        XCTAssertLessThanOrEqual(width, AdaptiveLayout.minimumSideBySideWidth / 2)
    }

    func testPanelNeverSitsBesideContentInCompactWidth() {
        XCTAssertFalse(AdaptiveLayout.usesSidePanel(containerWidth: 1_200, isRegularWidth: false))
    }

    func testNarrowRegularWindowOpensPanelAsSheet() {
        // 360 for the panel plus 360 for the page.
        XCTAssertFalse(AdaptiveLayout.usesSidePanel(containerWidth: 719, isRegularWidth: true))
        XCTAssertTrue(AdaptiveLayout.usesSidePanel(containerWidth: 720, isRegularWidth: true))
    }

    func testUnmeasuredWidthFollowsSizeClass() {
        XCTAssertTrue(AdaptiveLayout.usesSidePanel(containerWidth: nil, isRegularWidth: true))
        XCTAssertTrue(AdaptiveLayout.usesSidePanel(containerWidth: 0, isRegularWidth: true))
        XCTAssertFalse(AdaptiveLayout.usesSidePanel(containerWidth: nil, isRegularWidth: false))
    }
}
