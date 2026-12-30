import SwiftUI

struct BrowserTabsPanel: View {
    let tabs: [BrowserTab]
    let selectedID: UUID
    let onSelect: (BrowserTab) -> Void
    let onClose: (BrowserTab) -> Void
    let onNewTab: (Bool) -> Void
    let onClosePrivateTabs: () -> Void
    let onCloseOtherTabs: (BrowserTab) -> Void
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var searchText = ""

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let query = trimmedQuery
        let visibleTabs = Self.filterTrimmed(tabs, matching: query)
        let privateCount = tabs.reduce(into: 0) { count, tab in
            if tab.isPrivate { count += 1 }
        }
        let currentTab = tabs.count > 1 ? tabs.first(where: { $0.id == selectedID }) : nil
        let sectionHeader = query.isEmpty
            ? "Open Tabs (\(tabs.count))"
            : "Open Tabs (\(visibleTabs.count) of \(tabs.count))"

        NavigationStack {
            List {
                Section(sectionHeader) {
                    if visibleTabs.isEmpty && !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        ForEach(visibleTabs) { tab in
                            tabRow(tab)
                        }
                    }
                }
                Section {
                    Button("New Tab", systemImage: "plus.circle.fill") { onNewTab(false) }
                    Button("New Private Tab", systemImage: "hand.raised.fill") { onNewTab(true) }
                        .tint(.purple)
                }
                if privateCount > 0 || tabs.count > 1 {
                    Section {
                        if privateCount > 0 {
                            Button(
                                "Close Private Tabs (\(privateCount))",
                                systemImage: "hand.raised.slash",
                                role: .destructive,
                                action: onClosePrivateTabs
                            )
                        }
                        if let current = currentTab {
                            Button("Close Other Tabs", systemImage: "xmark.square", role: .destructive) {
                                onCloseOtherTabs(current)
                            }
                        }
                    }
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: "Search tabs"
            )
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { onDone() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func tabRow(_ tab: BrowserTab) -> some View {
        let candidateCount = tab.candidates.count
        return HStack(spacing: 12) {
            Button {
                onSelect(tab)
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
                    if candidateCount > 0 {
                        Label("\(candidateCount)", systemImage: "play.rectangle.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                    if tab.id == selectedID {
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
            .accessibilityValue(
                candidateCount == 0
                    ? ""
                    : (candidateCount == 1 ? "1 detected stream" : "\(candidateCount) detected streams")
            )
            .accessibilityAddTraits(tab.id == selectedID ? .isSelected : [])

            Button("Close", systemImage: "xmark.circle.fill") { onClose(tab) }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Close \(tab.title.isEmpty ? "tab" : tab.title)")
                .accessibilityIdentifier("Close")
        }
        .buttonStyle(.borderless)
    }

    static func filter(_ tabs: [BrowserTab], matching query: String) -> [BrowserTab] {
        filterTrimmed(tabs, matching: query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func filterTrimmed(_ tabs: [BrowserTab], matching trimmed: String) -> [BrowserTab] {
        guard !trimmed.isEmpty else { return tabs }
        return tabs.filter { tab in
            tab.title.localizedCaseInsensitiveContains(trimmed)
                || tab.address.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
