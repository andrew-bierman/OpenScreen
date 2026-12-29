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
        XCTAssertNil(cardModifier.tint)

        let capsuleModifier = OpenScreenGlassSurfaceModifier(in: Capsule())
        XCTAssertFalse(capsuleModifier.includeLegacyRim)
        XCTAssertNil(capsuleModifier.tint)

        let tintedModifier = OpenScreenGlassSurfaceModifier(
            in: RoundedRectangle(cornerRadius: 16, style: .continuous),
            tint: Color.accentColor.opacity(0.28),
            includeLegacyRim: true
        )
        XCTAssertTrue(tintedModifier.includeLegacyRim)
        XCTAssertNotNil(tintedModifier.tint)

        _ = Text("Ready")
            .openScreenGlassSurface(in: RoundedRectangle(cornerRadius: 36), includeLegacyRim: true)
        _ = Text("Controls")
            .openScreenGlassSurface(in: Capsule())
        _ = Text("Focused")
            .openScreenGlassSurface(in: Capsule(), tint: Color.accentColor, includeLegacyRim: true)
        _ = OpenScreenGlassContainer(spacing: 20) {
            HStack {
                Text("Play")
                Text("Pause")
            }
        }
    }
}
