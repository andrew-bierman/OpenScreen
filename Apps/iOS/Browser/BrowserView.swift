import SwiftUI
import CastCore

struct BrowserView: View {
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void
    let onPrivateSessionEnded: () -> Void
    /// Cast or TV controls share the trailing edge, so only one group of panels is open at a time.
    let isCompanionPanelOpen: Bool
    let onPanelOpened: () -> Void

    init(onPlay: @escaping (MediaCandidate) -> Void, onEnqueue: @escaping (MediaCandidate) -> Void, onPrivateSessionEnded: @escaping () -> Void = {}, isCompanionPanelOpen: Bool = false, onPanelOpened: @escaping () -> Void = {}) {
        self.onPlay = onPlay
        self.onEnqueue = onEnqueue
        self.onPrivateSessionEnded = onPrivateSessionEnded
        self.isCompanionPanelOpen = isCompanionPanelOpen
        self.onPanelOpened = onPanelOpened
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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var selected: BrowserTab { tabs.first(where: { $0.id == selectedID }) ?? tabs[0] }

    /// The inspector shows as a side column at regular width and as a sheet at compact width.
    /// Only the sheet can be swiped away. At regular width SwiftUI also reports a dismissal while it
    /// switches layouts on rotation, so that report is ignored and Done closes the column directly.
    private var isPanelPresented: Binding<Bool> {
        Binding(
            get: { activePanel != nil },
            set: { if !$0 && horizontalSizeClass != .regular { activePanel = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            BrowserPageView(tab: selected)
                .navigationTitle(selected.isPrivate ? "Private Browser" : "OpenScreen")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        GoogleCastButton().frame(width: 44, height: 44)
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Back", systemImage: "chevron.backward") { selected.webView.goBack() }
                            .disabled(!selected.canGoBack)
                        Button("Forward", systemImage: "chevron.forward") { selected.webView.goForward() }
                            .disabled(!selected.canGoForward)
                        Spacer()
                        Button("Library", systemImage: "book") { activePanel = .library }
                        Button("Tabs", systemImage: "square.on.square") { activePanel = .tabs }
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
                .overlay {
                    if selected.isPrivate && scenePhase != .active {
                        Color(.systemBackground).ignoresSafeArea().overlay {
                            VStack(spacing: 12) {
                                Image(systemName: "hand.raised.fill")
                                    .font(.largeTitle)
                                    .foregroundStyle(.purple)
                                Text("Private Browsing").font(.title2.bold())
                            }
                        }
                    }
                }
        }
        // Outside the stack, so the panel keeps its own title and Done button instead of merging into the browser's bar.
        .inspector(isPresented: isPanelPresented) {
            if let activePanel {
                panelView(for: activePanel)
                    .inspectorColumnWidth(min: 300, ideal: 360, max: 420)
            }
        }
        .onAppear(perform: connectHistory)
        .onChange(of: activePanel != nil) { _, isOpen in if isOpen { onPanelOpened() } }
        .onChange(of: isCompanionPanelOpen) { _, isOpen in if isOpen { activePanel = nil } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && tabs.contains(where: \.isPrivate) {
                activePanel = nil
                if phase == .background { onPrivateSessionEnded() }
            }
        }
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
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.title).font(.headline).lineLimit(1)
                                        if !tab.address.isEmpty {
                                            Text(tab.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if tab.id == selected.id {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                            Button("Close", systemImage: "xmark.circle.fill") { close(tab) }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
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
                    Button("Done") { activePanel = nil }.bold()
                }
            }
        }
        .presentationDetents([.medium, .large])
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
    private func close(_ tab: BrowserTab) {
        tab.close()
        tabs.removeAll { $0.id == tab.id }
        if tab.isPrivate && !tabs.contains(where: \.isPrivate) { onPrivateSessionEnded() }
        if tabs.isEmpty { addTab(isPrivate: false) }
        if selectedID == tab.id { selectedID = tabs.first?.id }
    }
}
