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

/// When the size class changes, the inspector tears down its sheet or column and reports a
/// dismissal, and by then the environment already holds the new size class. Ignoring that report
/// is not enough: the inspector stays torn down while its binding still reads true. So a size-class
/// change hides the panel and shows it again once the new layout is in place, and only a swipe on a
/// sheet that has settled at compact width counts as the person closing the panel. The column has
/// no swipe, so it closes through its Done button.
private struct PanelInspector<Panel: View>: ViewModifier {
    let isPresented: Bool
    let onDismiss: () -> Void
    let panel: () -> Panel

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isShown = false
    @State private var settledSizeClass: UserInterfaceSizeClass?
    @State private var relayout: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding(
                get: { isShown },
                set: { shown in
                    guard !shown else { return }
                    isShown = false
                    if relayout == nil, sizeClass == .compact, settledSizeClass == .compact { onDismiss() }
                }
            )) {
                panel()
            }
            .onChange(of: isPresented, initial: true) { _, presented in
                if !presented {
                    relayout?.cancel()
                    relayout = nil
                    isShown = false
                } else if relayout == nil {
                    isShown = true
                }
            }
            .onChange(of: sizeClass, initial: true) { oldValue, newValue in
                settledSizeClass = newValue
                guard oldValue != newValue, isPresented else { return }
                relayout?.cancel()
                isShown = false
                relayout = Task { @MainActor in
                    // Long enough for the old sheet or column to finish closing.
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    relayout = nil
                    // Closing during the wait cancels this task, so the panel is still wanted here.
                    isShown = true
                }
            }
    }
}
