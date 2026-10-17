import SwiftUI
import CastCore

struct BrowserView: View {
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void
    let onPrivateSessionEnded: () -> Void

    init(onPlay: @escaping (MediaCandidate) -> Void, onEnqueue: @escaping (MediaCandidate) -> Void, onPrivateSessionEnded: @escaping () -> Void = {}) {
        self.onPlay = onPlay
        self.onEnqueue = onEnqueue
        self.onPrivateSessionEnded = onPrivateSessionEnded
    }
    @State private var library = BrowserLibrary()
    @State private var tabs: [BrowserTab] = [BrowserTab()]
    @State private var selectedID: UUID?
    @State private var showingTabs = false
    @State private var showingLibrary = false
    @State private var showingMedia = false
    @Environment(\.scenePhase) private var scenePhase
    private var selected: BrowserTab { tabs.first(where: { $0.id == selectedID }) ?? tabs[0] }

    var body: some View {
        NavigationStack {
            BrowserPageView(tab: selected)
                .navigationTitle(selected.isPrivate ? "Private Browser" : "Browser")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        GoogleCastButton().frame(width: 44, height: 44)
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Back", systemImage: "chevron.backward") { selected.webView.goBack() }
                        Button("Forward", systemImage: "chevron.forward") { selected.webView.goForward() }
                        Spacer()
                        Button("Library", systemImage: "book") { showingLibrary = true }
                        Button("Tabs", systemImage: "square.on.square") { showingTabs = true }
                        Button("Media: \(selected.candidates.count)", systemImage: "play.rectangle") { showingMedia = true }
                    }
                }
                .sheet(isPresented: $showingTabs) {
                    NavigationStack {
                        List {
                            ForEach(tabs) { tab in
                                HStack {
                                    Button { selectedID = tab.id; showingTabs = false } label: {
                                        Label(tab.title, systemImage: tab.isPrivate ? "hand.raised" : "globe")
                                    }
                                    Spacer()
                                    Button("Close", systemImage: "xmark") { close(tab) }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                                }.buttonStyle(.borderless)
                            }
                            Button("New Tab", systemImage: "plus") { addTab(isPrivate: false) }
                            Button("New Private Tab", systemImage: "hand.raised") { addTab(isPrivate: true) }
                        }
                        .navigationTitle("Tabs")
                        .toolbar { Button("Done") { showingTabs = false } }
                    }
                }
                .sheet(isPresented: $showingLibrary) {
                    BrowserLibraryView(library: library, canBookmark: !selected.isPrivate, onBookmark: { library.bookmark(selected) }, onOpen: { url in selected.load(url); showingLibrary = false })
                }
                .sheet(isPresented: $showingMedia) {
                    BrowserMediaView(tab: selected, onPlay: { candidate in showingMedia = false; onPlay(candidate) }, onEnqueue: onEnqueue)
                }
                .overlay {
                    if selected.isPrivate && scenePhase != .active {
                        Color(.systemBackground).ignoresSafeArea().overlay { Label("Private Browsing", systemImage: "hand.raised").font(.title) }
                    }
                }
        }
        .onAppear(perform: connectHistory)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && tabs.contains(where: \.isPrivate) {
                showingTabs = false
                showingMedia = false
                showingLibrary = false
                if phase == .background { onPrivateSessionEnded() }
            }
        }
    }

    private func connectHistory() {
        for tab in tabs { tab.onVisit = { library.visited($0) } }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if selected.webView.url == nil, let index = arguments.firstIndex(of: "--fixture-url"), arguments.indices.contains(index + 1), let url = URL(string: arguments[index + 1]) {
            selected.load(url)
        }
        #endif
    }
    private func addTab(isPrivate: Bool) {
        let tab = BrowserTab(isPrivate: isPrivate)
        tab.onVisit = { library.visited($0) }
        tabs.append(tab)
        selectedID = tab.id
        showingTabs = false
    }
    private func close(_ tab: BrowserTab) {
        tab.close()
        tabs.removeAll { $0.id == tab.id }
        if tab.isPrivate && !tabs.contains(where: \.isPrivate) { onPrivateSessionEnded() }
        if tabs.isEmpty { addTab(isPrivate: false) }
        if selectedID == tab.id { selectedID = tabs.first?.id }
    }
}
