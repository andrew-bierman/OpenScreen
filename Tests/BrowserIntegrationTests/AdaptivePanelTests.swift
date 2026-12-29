import SwiftUI
import XCTest
@testable import OpenScreen

@MainActor
final class AdaptivePanelTests: XCTestCase {
    /// The browser's panel sits inside the TV panel's view. In this window both fit as a column, but the
    /// browser's does not fit in what an open TV column leaves.
    func testOpeningTheInnerPanelReplacesTheOuterColumnWithoutASheet() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let panels = Panels()
        let controller = UIHostingController(rootView: NestedPanels(panels: panels))
        controller.traitOverrides.horizontalSizeClass = .regular
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        panels.outer = true
        try await waitUntil { panels.outerWidth == 360 && panels.contentWidth < 700 }

        var sheets = 0
        panels.inner = true
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(10))
            if controller.presentedViewController != nil { sheets += 1 }
        }
        XCTAssertEqual(sheets, 0, "A sheet was on screen while the columns changed places.")
        XCTAssertFalse(panels.outer)
        XCTAssertTrue(panels.inner)
        XCTAssertEqual(panels.innerWidth, 360)

        // The same view does use a sheet when the window has no room, so the check above can see one.
        window.frame.size.width = 600
        try await waitUntil { controller.presentedViewController != nil }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out")
        throw CancellationError()
    }
}

@MainActor @Observable
private final class Panels {
    var outer = false
    var inner = false
    var contentWidth: Double = 0
    var outerWidth: Double = 0
    var innerWidth: Double = 0
}

/// Wired like AppView and BrowserView: opening the inner panel closes the outer one.
private struct NestedPanels: View {
    let panels: Panels

    var body: some View {
        Color.clear
            .onGeometryChange(for: Double.self) { $0.size.width } action: { panels.contentWidth = $0 }
            .adaptivePanel(isPresented: panels.inner, onDismiss: { panels.inner = false }) {
                Text("Inner").frame(maxWidth: .infinity)
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { panels.innerWidth = $0 }
            }
            .onChange(of: panels.inner) { _, isOpen in if isOpen { panels.outer = false } }
            .adaptivePanel(isPresented: panels.outer, onDismiss: { panels.outer = false }) {
                Text("Outer").frame(maxWidth: .infinity)
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { panels.outerWidth = $0 }
            }
    }
}
