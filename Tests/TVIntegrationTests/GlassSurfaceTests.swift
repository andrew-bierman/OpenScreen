import SwiftUI
import XCTest
@testable import OpenScreenTV

@MainActor
final class GlassSurfaceTests: XCTestCase {
    func testGlassSurfaceModifierConfigurationAndViewConstruction() {
        let cardModifier = OpenScreenGlassSurfaceModifier(
            in: RoundedRectangle(cornerRadius: 36),
            includeLegacyRim: true
        )
        XCTAssertTrue(cardModifier.includeLegacyRim)

        let capsuleModifier = OpenScreenGlassSurfaceModifier(in: Capsule())
        XCTAssertFalse(capsuleModifier.includeLegacyRim)

        _ = Text("Ready")
            .openScreenGlassSurface(in: RoundedRectangle(cornerRadius: 36), includeLegacyRim: true)
        _ = Text("Controls")
            .openScreenGlassSurface(in: Capsule())
    }
}
