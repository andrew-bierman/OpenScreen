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

    init(onPlay: @escaping (MediaCandidate) -> Void, onEnqueue: @escaping (MediaCandidate) -> Void, isQueued: @escaping (MediaCandidate) -> Bool, onPrivateSessionEnded: @escaping () -> Void = {}, pageRequest: BrowserPageRequest? = nil, isCompanionPanelOpen: Bool = false, onPanelOpened: @escaping () -> Void = {}, onPlaySample: @escaping () -> Void = {}, onTrySimulatedTV: @escaping () -> Void = {}, sessionActions: [BrowserSessionAction] = [], hasMiniControls: Bool = false, @ViewBuilder miniControls: () -> MiniControls) {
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
    private enum BrowserPanel: String, Identifiable {
        case tabs, library, media
        var id: String { rawValue }
    }

    @State private var library = BrowserLibrary()
    @State private var tabs: [BrowserTab] = [BrowserTab()]
    @State private var selectedID: UUID?
    @State private var activePanel: BrowserPanel?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
            Button("Close Tab") { close(selected) }
                .keyboardShortcut("w", modifiers: .command)
            Button("Reload") { selected.reloadForDiscovery() }
                .keyboardShortcut("r", modifiers: .command)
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
            tabsPanel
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

    private var tabsPanel: some View {
        NavigationStack {
            List {
                Section("Open Tabs (\(tabs.count))") {
                    ForEach(tabs) { tab in
                        HStack(spacing: 12) {
                            Button {
                                selectedID = tab.id
                                activePanel = nil
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: tab.isPrivate ? "hand.raised.fill" : "globe")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background((tab.isPrivate ? Color.purple : Color.blue).gradient, in: RoundedRectangle(cornerRadius: 8))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.title).font(.headline).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                        if !tab.address.isEmpty {
                                            Text(tab.address).font(.caption).foregroundStyle(.secondary).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                        }
                                    }
                                    Spacer()
                                    if tab.id == selected.id {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.tint)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(tab.isPrivate ? "Private tab, \(tab.title)" : tab.title)
                            .accessibilityAddTraits(tab.id == selected.id ? .isSelected : [])
                            Button("Close", systemImage: "xmark.circle.fill") { close(tab) }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityLabel("Close \(tab.title.isEmpty ? "tab" : tab.title)")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Section {
                    Button("New Tab", systemImage: "plus.circle.fill") { addTab(isPrivate: false) }
                    Button("New Private Tab", systemImage: "hand.raised.fill") { addTab(isPrivate: true) }
                        .tint(.purple)
                }
            }
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { activePanel = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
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

    #if os(iOS) && compiler(>=6.4)
    @available(iOS 27.1, *)
    private struct VerticalBarBrowserChrome: ViewModifier {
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

    private struct BrowserSessionBarContent<Controls: View>: View {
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
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.horizontal)
            .padding(.vertical, isCompactHeight ? 4 : 8)
            .frame(maxWidth: .infinity)
        }

        private var actionButtons: some View {
            ForEach(sessionActions) { item in
                horizontalButton(item)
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

    private func focusAddressBar() {
        activePanel = nil
        Task { @MainActor in
            await Task.yield()
            let textFields = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .filter(\.isKeyWindow)
                .flatMap { Self.findTextFields(in: $0) }
            if let field = textFields.first {
                field.becomeFirstResponder()
                field.selectAll(nil)
            }
        }
    }

    private static func findTextFields(in view: UIView) -> [UITextField] {
        var result: [UITextField] = []
        if let field = view as? UITextField {
            result.append(field)
        }
        for subview in view.subviews {
            result.append(contentsOf: findTextFields(in: subview))
        }
        return result
    }
}
