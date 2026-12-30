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

    private var filteredTabs: [BrowserTab] {
        Self.filter(tabs, matching: trimmedQuery)
    }

    private var privateTabCount: Int {
        tabs.filter(\.isPrivate).count
    }

    private var tabsSectionHeader: String {
        if trimmedQuery.isEmpty {
            return "Open Tabs (\(tabs.count))"
        }
        return "Open Tabs (\(filteredTabs.count) of \(tabs.count))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section(tabsSectionHeader) {
                    if filteredTabs.isEmpty && !trimmedQuery.isEmpty {
                        ContentUnavailableView.search(text: trimmedQuery)
                    } else {
                        ForEach(filteredTabs) { tab in
                            tabRow(tab)
                        }
                    }
                }
                Section {
                    Button("New Tab", systemImage: "plus.circle.fill") { onNewTab(false) }
                    Button("New Private Tab", systemImage: "hand.raised.fill") { onNewTab(true) }
                        .tint(.purple)
                }
                if privateTabCount > 0 || tabs.count > 1 {
                    Section {
                        if privateTabCount > 0 {
                            Button(
                                "Close Private Tabs (\(privateTabCount))",
                                systemImage: "hand.raised.slash",
                                role: .destructive,
                                action: onClosePrivateTabs
                            )
                        }
                        if tabs.count > 1, let current = tabs.first(where: { $0.id == selectedID }) {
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
        HStack(spacing: 12) {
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
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return tabs }
        return tabs.filter { tab in
            tab.title.localizedCaseInsensitiveContains(trimmed)
                || tab.address.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
