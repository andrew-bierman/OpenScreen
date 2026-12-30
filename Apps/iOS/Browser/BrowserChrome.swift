import SwiftUI

enum BrowserPanel: String, Identifiable {
    case tabs, library, media
    var id: String { rawValue }
}

#if os(iOS) && compiler(>=6.4)
@available(iOS 27.1, *)
struct VerticalBarBrowserChrome<MiniControls: View>: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    @Bindable var tab: BrowserTab
    let onOpenPanel: (BrowserPanel) -> Void
    let sessionActions: [BrowserSessionAction]
    let hasMiniControls: Bool
    let miniControls: MiniControls
    let isCompactHeight: Bool

    private var usesVerticalBar: Bool { toolbarVerticalEdge != nil }

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom, spacing: 0) {
                let showActions = !usesVerticalBar && !sessionActions.isEmpty
                if hasMiniControls || showActions {
                    BrowserSessionBarContent(
                        sessionActions: showActions ? sessionActions : [],
                        hasMiniControls: hasMiniControls,
                        miniControls: miniControls,
                        isCompactHeight: isCompactHeight
                    )
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Back", systemImage: "chevron.backward") { tab.webView.goBack() }
                        .disabled(!tab.canGoBack)
                    Button("Forward", systemImage: "chevron.forward") { tab.webView.goForward() }
                        .disabled(!tab.canGoForward)
                }
                .visibilityPriority(.high)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Library", systemImage: "book") { onOpenPanel(.library) }
                    Button("Tabs", systemImage: "square.on.square") { onOpenPanel(.tabs) }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Media", systemImage: tab.candidates.isEmpty ? "play.rectangle" : "play.rectangle.fill") {
                        onOpenPanel(.media)
                    }
                    .foregroundStyle(tab.candidates.isEmpty ? Color.primary : Color.accentColor)
                    .badge(tab.candidates.count)
                    .accessibilityLabel("Media: \(tab.candidates.count)")
                }
                .visibilityPriority(.high)
                if usesVerticalBar && !sessionActions.isEmpty {
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                    ForEach(sessionActions) { item in
                        ToolbarItem(placement: .bottomBar) {
                            sessionToolbarButton(item)
                        }
                        .visibilityPriority(item.isProminent ? .high : .automatic)
                    }
                }
            }
    }

    @ViewBuilder
    private func sessionToolbarButton(_ item: BrowserSessionAction) -> some View {
        if let accessibilityLabel = item.accessibilityLabel {
            Button(item.title, systemImage: item.systemImage, action: item.action)
                .foregroundStyle(item.isProminent ? Color.accentColor : Color.primary)
                .badge(item.badgeCount ?? 0)
                .accessibilityLabel(accessibilityLabel)
        } else {
            Button(item.title, systemImage: item.systemImage, action: item.action)
                .foregroundStyle(item.isProminent ? Color.accentColor : Color.primary)
                .badge(item.badgeCount ?? 0)
        }
    }
}
#endif

struct BrowserSessionBarContent<Controls: View>: View {
    let sessionActions: [BrowserSessionAction]
    let hasMiniControls: Bool
    let miniControls: Controls
    let isCompactHeight: Bool

    var body: some View {
        VStack(spacing: 8) {
            if hasMiniControls {
                miniControls
            }
            if !sessionActions.isEmpty {
                OpenScreenGlassContainer(spacing: 8) {
                    if isCompactHeight {
                        // One row saves height in landscape. Large text falls back to a stack.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { actionButtons }
                            VStack(spacing: 8) { actionButtons }
                        }
                    } else {
                        VStack(spacing: 8) { actionButtons }
                    }
                }
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, isCompactHeight ? 4 : 8)
        .frame(maxWidth: .infinity)
    }

    private var actionButtons: some View {
        ForEach(sessionActions) { item in
            styledHorizontalButton(item)
        }
    }

    @ViewBuilder
    private func styledHorizontalButton(_ item: BrowserSessionAction) -> some View {
        if #available(iOS 26.0, *) {
            if item.isProminent {
                horizontalButton(item)
                    .buttonStyle(.glassProminent)
            } else {
                horizontalButton(item)
                    .buttonStyle(.glass)
            }
        } else {
            horizontalButton(item)
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func horizontalButton(_ item: BrowserSessionAction) -> some View {
        if let accessibilityLabel = item.accessibilityLabel {
            Button(action: item.action) {
                horizontalLabel(item)
            }
            .accessibilityLabel(accessibilityLabel)
        } else {
            Button(action: item.action) {
                horizontalLabel(item)
            }
        }
    }

    @ViewBuilder
    private func horizontalLabel(_ item: BrowserSessionAction) -> some View {
        if item.fillsHorizontalBar {
            Label(item.horizontalTitle, systemImage: item.systemImage)
                .frame(maxWidth: .infinity)
        } else {
            Label(item.horizontalTitle, systemImage: item.systemImage)
        }
    }
}
