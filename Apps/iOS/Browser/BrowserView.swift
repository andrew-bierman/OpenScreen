import SwiftUI
import UIKit
import CastCore

/// Asks the browser to show a page again. The ID makes repeated requests for one page distinct.
struct BrowserPageRequest: Equatable {
    let id = UUID()
    let url: URL
    let isPrivate: Bool
}

/// An active playback or receiver action surfaced by the browser shell. Moves into the vertical
/// toolbar on iOS 27.1+ when the system supports one; stays in the compact bottom bar otherwise.
struct BrowserSessionAction: Identifiable {
    let id: String
    let title: String
    let horizontalTitle: String
    let systemImage: String
    let badgeCount: Int?
    let isProminent: Bool
    let fillsHorizontalBar: Bool
    let accessibilityLabel: String?
    let action: @MainActor () -> Void
}

struct BrowserView<MiniControls: View>: View {
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void
    let isQueued: (MediaCandidate) -> Bool
    let onPrivateSessionEnded: () -> Void
    let pageRequest: BrowserPageRequest?
    /// Cast or TV controls share the trailing edge, so only one group of panels is open at a time.
    let isCompanionPanelOpen: Bool
    let onPanelOpened: () -> Void
    let onPlaySample: () -> Void
    let onTrySimulatedTV: () -> Void
    let sessionActions: [BrowserSessionAction]
    let hasMiniControls: Bool
    /// Horizontal mini-player controls shown between the page and the bottom toolbar.
    let miniControls: MiniControls

    init(
        onPlay: @escaping (MediaCandidate) -> Void,
        onEnqueue: @escaping (MediaCandidate) -> Void,
        isQueued: @escaping (MediaCandidate) -> Bool,
        onPrivateSessionEnded: @escaping () -> Void = {},
        pageRequest: BrowserPageRequest? = nil,
        isCompanionPanelOpen: Bool = false,
        onPanelOpened: @escaping () -> Void = {},
        onPlaySample: @escaping () -> Void = {},
        onTrySimulatedTV: @escaping () -> Void = {},
        sessionActions: [BrowserSessionAction] = [],
        hasMiniControls: Bool = false,
        @ViewBuilder miniControls: () -> MiniControls
    ) {
        self.onPlay = onPlay
        self.onEnqueue = onEnqueue
        self.isQueued = isQueued
        self.onPrivateSessionEnded = onPrivateSessionEnded
        self.pageRequest = pageRequest
        self.isCompanionPanelOpen = isCompanionPanelOpen
        self.onPanelOpened = onPanelOpened
        self.onPlaySample = onPlaySample
        self.onTrySimulatedTV = onTrySimulatedTV
        self.sessionActions = sessionActions
        self.hasMiniControls = hasMiniControls
        self.miniControls = miniControls()
    }

    @State private var library = BrowserLibrary()
    @State private var tabs: [BrowserTab] = [BrowserTab()]
    @State private var selectedID: UUID?
    @State private var activePanel: BrowserPanel?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var selected: BrowserTab { tabs.first(where: { $0.id == selectedID }) ?? tabs[0] }
    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        NavigationStack {
            browserPage
                .navigationTitle(selected.isPrivate ? "Private Browser" : "OpenScreen")
                .navigationBarTitleDisplayMode(.inline)
        }
        // Outside the stack, so it also hides the address in the navigation bar from the app switcher.
        .overlay {
            if selected.isPrivate && scenePhase != .active {
                Color(.systemBackground).ignoresSafeArea().overlay {
                    VStack(spacing: 12) {
                        Image(systemName: "hand.raised.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.purple)
                            .accessibilityHidden(true)
                        Text("Private Browsing").font(.title2.bold())
                    }
                }
            }
        }
        // Outside the stack, so the panel keeps its own title and Done button instead of merging into the browser's bar.
        .adaptivePanel(isPresented: activePanel != nil, onDismiss: { activePanel = nil }) {
            if let activePanel {
                panelView(for: activePanel)
            }
        }
        .onAppear(perform: connectHistory)
        .onChange(of: activePanel != nil) { _, isOpen in if isOpen { onPanelOpened() } }
        .onChange(of: pageRequest) { _, request in if let request { reopen(request) } }
        .onChange(of: isCompanionPanelOpen) { _, isOpen in if isOpen { activePanel = nil } }
        .onChange(of: scenePhase) { _, phase in
            // The owner of playback ends private sessions when the app leaves the foreground.
            if phase != .active && tabs.contains(where: \.isPrivate) { activePanel = nil }
        }
        .background { keyboardShortcutButtons }
    }

    private var keyboardShortcutButtons: some View {
        Group {
            Button("Focus Address Bar") { focusAddressBar() }
                .keyboardShortcut("l", modifiers: .command)
            Button("New Tab") { addTab(isPrivate: false) }
                .keyboardShortcut("t", modifiers: .command)
            Button("New Private Tab") { addTab(isPrivate: true) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Close Tab") { close(selected) }
                .keyboardShortcut("w", modifiers: .command)
            Button("Reload") { selected.reloadForDiscovery() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Back") { if selected.canGoBack { selected.webView.goBack() } }
                .keyboardShortcut("[", modifiers: .command)
            Button("Forward") { if selected.canGoForward { selected.webView.goForward() } }
                .keyboardShortcut("]", modifiers: .command)
            Button("Bookmark Page") { if !selected.isPrivate { library.bookmark(selected) } }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("Toggle Media") { activePanel = activePanel == .media ? nil : .media }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Toggle Tabs") { activePanel = activePanel == .tabs ? nil : .tabs }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Toggle Library") { activePanel = activePanel == .library ? nil : .library }
                .keyboardShortcut("y", modifiers: .command)
            ForEach(1...9, id: \.self) { slot in
                Button("Tab \(slot)") { selectTab(at: slot - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot)")), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func panelView(for panel: BrowserPanel) -> some View {
        switch panel {
        case .tabs:
            BrowserTabsPanel(
                tabs: tabs,
                selectedID: selected.id,
                onSelect: { tab in
                    selectedID = tab.id
                    activePanel = nil
                },
                onClose: { close($0) },
                onNewTab: { addTab(isPrivate: $0) },
                onClosePrivateTabs: closePrivateTabs,
                onCloseOtherTabs: { closeOtherTabs(keeping: $0) },
                onDone: { activePanel = nil }
            )
        case .library:
            BrowserLibraryView(
                library: library,
                canBookmark: !selected.isPrivate,
                onBookmark: { library.bookmark(selected) },
                onOpen: { url in
                    selected.load(url)
                    activePanel = nil
                },
                onPlaySample: {
                    activePanel = nil
                    onPlaySample()
                },
                onTrySimulatedTV: {
                    activePanel = nil
                    onTrySimulatedTV()
                },
                onClose: { activePanel = nil }
            )
        case .media:
            BrowserMediaView(
                tab: selected,
                onPlay: { candidate in
                    activePanel = nil
                    onPlay(candidate)
                },
                onEnqueue: onEnqueue,
                isQueued: isQueued,
                onClose: { activePanel = nil }
            )
        }
    }

    @ViewBuilder
    private var browserPage: some View {
        let page = BrowserPageView(tab: selected, onPlaySample: onPlaySample, onTrySimulatedTV: onTrySimulatedTV)
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.1, *) {
            // Inside the stack so toolbarVerticalEdge reflects the NavigationStack's bar axis and
            // all bottom-bar items share one deterministic toolbar declaration.
            page.modifier(
                VerticalBarBrowserChrome(
                    tab: selected,
                    onOpenPanel: { activePanel = $0 },
                    sessionActions: sessionActions,
                    hasMiniControls: hasMiniControls,
                    miniControls: miniControls,
                    isCompactHeight: isCompactHeight
                )
            )
        } else if #available(iOS 27, *) {
            page
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    horizontalSessionBar(includeActions: true)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        navigationButtons
                    }
                    .visibilityPriority(.high)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItemGroup(placement: .bottomBar) {
                        panelButtons
                    }
                    ToolbarItem(placement: .bottomBar) {
                        mediaButton
                    }
                    .visibilityPriority(.high)
                }
        } else {
            legacyBrowserPage(page)
        }
        #else
        legacyBrowserPage(page)
        #endif
    }

    @ViewBuilder
    private func legacyBrowserPage(_ page: BrowserPageView) -> some View {
        if #available(iOS 26, *) {
            page
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    horizontalSessionBar(includeActions: true)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        navigationButtons
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItemGroup(placement: .bottomBar) {
                        panelButtons
                        mediaButton
                    }
                }
        } else {
            page
                // Inside the stack: an inset outside it is drawn over the bottom toolbar and takes its taps.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    horizontalSessionBar(includeActions: true)
                        // Not extended into the bottom safe area, which belongs to the toolbar.
                        .background(.bar, ignoresSafeAreaEdges: .horizontal)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        navigationButtons
                        Spacer()
                        panelButtons
                        mediaButton
                    }
                }
        }
    }

    @ViewBuilder
    private var navigationButtons: some View {
        Button("Back", systemImage: "chevron.backward") { selected.webView.goBack() }
            .disabled(!selected.canGoBack)
        Button("Forward", systemImage: "chevron.forward") { selected.webView.goForward() }
            .disabled(!selected.canGoForward)
    }

    @ViewBuilder
    private var panelButtons: some View {
        Button("Library", systemImage: "book") { activePanel = .library }
        Button("Tabs", systemImage: "square.on.square") { activePanel = .tabs }
    }

    @ViewBuilder
    private var mediaButton: some View {
        if #available(iOS 26, *) {
            Button("Media", systemImage: selected.candidates.isEmpty ? "play.rectangle" : "play.rectangle.fill") {
                activePanel = .media
            }
            .foregroundStyle(selected.candidates.isEmpty ? Color.primary : Color.accentColor)
            .badge(selected.candidates.count)
            .accessibilityLabel("Media: \(selected.candidates.count)")
        } else {
            Button {
                activePanel = .media
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: selected.candidates.isEmpty ? "play.rectangle" : "play.rectangle.fill")
                    if !selected.candidates.isEmpty {
                        Text("\(selected.candidates.count)")
                            .font(.caption.bold())
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(selected.candidates.isEmpty ? Color.primary : Color.accentColor)
            }
            .accessibilityLabel("Media: \(selected.candidates.count)")
        }
    }

    @ViewBuilder
    private func horizontalSessionBar(includeActions: Bool) -> some View {
        let showActions = includeActions && !sessionActions.isEmpty
        if hasMiniControls || showActions {
            BrowserSessionBarContent(
                sessionActions: showActions ? sessionActions : [],
                hasMiniControls: hasMiniControls,
                miniControls: miniControls,
                isCompactHeight: isCompactHeight
            )
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    @State private var openedScreenshot = false
    #endif

    private func connectHistory() {
        for tab in tabs { connect(tab) }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        #if targetEnvironment(simulator)
        if !openedScreenshot {
            openedScreenshot = true
            if arguments.contains("--screenshot-private") { addTab(isPrivate: true) }
            if arguments.contains("--screenshot-tabs") { activePanel = .tabs }
        }
        #endif
        if selected.webView.url == nil, let index = arguments.firstIndex(of: "--fixture-url"), arguments.indices.contains(index + 1), let url = URL(string: arguments[index + 1]) {
            selected.load(url)
        }
        #endif
    }

    private func connect(_ tab: BrowserTab) {
        tab.onVisit = { library.visited($0) }
        tab.onTitleChange = { library.titleChanged($0) }
    }

    private func addTab(isPrivate: Bool) {
        let tab = BrowserTab(isPrivate: isPrivate)
        connect(tab)
        tabs.append(tab)
        selectedID = tab.id
        activePanel = nil
    }

    /// Reloads the page where it is still open; otherwise uses a blank tab or a new one, never another page's tab.
    private func reopen(_ request: BrowserPageRequest) {
        activePanel = nil
        if let tab = tabs.first(where: { $0.isPrivate == request.isPrivate && $0.webView.url == request.url }) {
            selectedID = tab.id
            tab.reloadForDiscovery()
            return
        }
        if selected.isPrivate != request.isPrivate || selected.webView.url != nil { addTab(isPrivate: request.isPrivate) }
        selected.load(request.url)
    }

    private func close(_ tab: BrowserTab) {
        tab.close()
        tabs.removeAll { $0.id == tab.id }
        if tab.isPrivate && !tabs.contains(where: \.isPrivate) { onPrivateSessionEnded() }
        if tabs.isEmpty { addTab(isPrivate: false) }
        if selectedID == tab.id { selectedID = tabs.first?.id }
    }

    private func closePrivateTabs() {
        let privateTabs = tabs.filter(\.isPrivate)
        guard !privateTabs.isEmpty else { return }
        for tab in privateTabs { tab.close() }
        tabs.removeAll(where: \.isPrivate)
        onPrivateSessionEnded()
        if tabs.isEmpty {
            let fresh = BrowserTab(isPrivate: false)
            connect(fresh)
            tabs.append(fresh)
            selectedID = fresh.id
        } else if !tabs.contains(where: { $0.id == selectedID }) {
            selectedID = tabs.first?.id
        }
    }

    private func closeOtherTabs(keeping keepTab: BrowserTab) {
        guard tabs.contains(where: { $0.id == keepTab.id }) else { return }
        let hadPrivate = tabs.contains(where: \.isPrivate)
        for tab in tabs where tab.id != keepTab.id {
            tab.close()
        }
        tabs.removeAll { $0.id != keepTab.id }
        if hadPrivate && !tabs.contains(where: \.isPrivate) {
            onPrivateSessionEnded()
        }
        selectedID = keepTab.id
    }

    private func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedID = tabs[index].id
        activePanel = nil
    }

    private func focusAddressBar() {
        activePanel = nil
        Task { @MainActor in
            await Task.yield()
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows where window.isKeyWindow {
                    if let field = Self.findFirstTextField(in: window) {
                        field.becomeFirstResponder()
                        field.selectAll(nil)
                        return
                    }
                }
            }
        }
    }

    private static func findFirstTextField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField {
            return field
        }
        for subview in view.subviews {
            if let found = findFirstTextField(in: subview) {
                return found
            }
        }
        return nil
    }
}
