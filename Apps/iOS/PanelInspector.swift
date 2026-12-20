import SwiftUI

extension View {
    /// Shows a panel as a side column at regular width and as a sheet at compact width.
    func panelInspector<Panel: View>(
        isPresented: Bool,
        onDismiss: @escaping () -> Void,
        @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        modifier(PanelInspector(isPresented: isPresented, onDismiss: onDismiss, panel: panel))
    }
}

/// SwiftUI reports a dismissal while it moves an inspector between column and sheet on a
/// size-class change, and by then the environment already holds the new size class. Only a
/// swipe on a sheet that has settled at compact width counts as the user closing the panel.
/// The column has no swipe, so it closes through its Done button.
private struct PanelInspector<Panel: View>: ViewModifier {
    /// Longer than the layout switch, and shorter than a person can rotate and then swipe a sheet away.
    private static var settleInterval: TimeInterval { 1 }

    let isPresented: Bool
    let onDismiss: () -> Void
    let panel: () -> Panel

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var settledSizeClass: UserInterfaceSizeClass?
    @State private var sizeClassChangedAt = Date.distantPast

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding(
                get: { isPresented },
                set: { presented in
                    guard !presented, sizeClass == .compact, settledSizeClass == .compact,
                          Date.now.timeIntervalSince(sizeClassChangedAt) > Self.settleInterval else { return }
                    onDismiss()
                }
            )) {
                panel()
            }
            .onChange(of: sizeClass, initial: true) { _, newValue in
                if settledSizeClass != nil { sizeClassChangedAt = .now }
                settledSizeClass = newValue
            }
    }
}
