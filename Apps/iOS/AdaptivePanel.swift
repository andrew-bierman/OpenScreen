import CastCore
import SwiftUI

extension View {
    /// Shows a panel as a side column at regular width and as a sheet at compact width.
    func adaptivePanel<Panel: View>(
        isPresented: Bool,
        onDismiss: @escaping () -> Void,
        @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        modifier(AdaptivePanel(isPresented: isPresented, onDismiss: onDismiss, panel: panel))
    }
}

/// Used instead of `inspector`, which moves the browser into a new container when the size class
/// changes. On iOS 27.3 that crashes in UINavigationBar when a Pro Max iPhone rotates with a panel open.
/// Here the content keeps its place and only the panel moves between the column and the sheet.
private struct AdaptivePanel<Panel: View>: ViewModifier {
    let isPresented: Bool
    let onDismiss: () -> Void
    let panel: () -> Panel

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isSheetShown = false
    /// Read when the sheet has closed. State gives the current value there, not the one from when it opened.
    @State private var isSheetWanted = false
    /// Nil until the first layout pass, so a regular-width window starts with the column.
    @State private var containerWidth: Double?
    private var isColumn: Bool {
        AdaptiveLayout.usesSidePanel(containerWidth: containerWidth, isRegularWidth: sizeClass == .regular)
    }

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content
            if isPresented && isColumn {
                Divider().ignoresSafeArea()
                panel()
                    .frame(width: AdaptiveLayout.sidePanelWidth)
                    .environment(\.horizontalSizeClass, .compact)
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { containerWidth = $0 }
        // Rotation also closes the sheet, and reports that before the size class changes. So wait until it
        // has closed: if a sheet is still wanted then, the person swiped it away.
        .sheet(isPresented: $isSheetShown, onDismiss: { if isSheetWanted && !isSheetShown { onDismiss() } }) {
            // The default sheet is glass at the medium height, and the page and toolbar show through the list.
            panel().presentationBackground(Color(.systemGroupedBackground))
        }
        .onChange(of: isPresented && !isColumn, initial: true) { _, wanted in
            isSheetWanted = wanted
            isSheetShown = wanted
        }
    }
}

/// Supplies both a title and symbol on iOS 26+ so adaptive bars (including iPhone Duo's vertical
/// bar on iOS 27.1+) can place the action, while keeping the text-only button on earlier systems.
struct DoneToolbarButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            Button("Done", systemImage: "checkmark", action: action)
        } else {
            Button("Done", action: action).bold()
        }
    }
}
