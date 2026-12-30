import SwiftUI
import UIKit

struct BrowserPageView: View {
    @Bindable var tab: BrowserTab
    let onPlaySample: () -> Void
    let onTrySimulatedTV: () -> Void

    private var isProtected: Bool { tab.protectionEnabled && tab.protectionReady }
    private var showsProgress: Bool { tab.isLoading && tab.estimatedProgress > 0 && tab.estimatedProgress < 1 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BrowserWebView(tab: tab).id(tab.id)
                if tab.webView.url == nil {
                    startPage
                }
            }
            .overlay(alignment: .top) {
                if showsProgress {
                    ProgressView(value: tab.estimatedProgress)
                        .progressViewStyle(.linear)
                        .accessibilityHidden(true)
                }
            }
            statusMessages
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { siteMenu }
            #if os(iOS) && compiler(>=6.4)
            if #available(iOS 27.1, *) {
                ToolbarItem(placement: .principal) {
                    BrowserAddressField(tab: tab).id(tab.id)
                }
                .axisBehavior(.horizontalOnly)
                ToolbarItem(placement: .topBarPinnedTrailing) {
                    GoogleCastButton().frame(width: 44, height: 44)
                }
                .axisBehavior(.verticalPreferred)
            } else if #available(iOS 27, *) {
                ToolbarItem(placement: .principal) {
                    BrowserAddressField(tab: tab).id(tab.id)
                }
                ToolbarItem(placement: .topBarPinnedTrailing) {
                    GoogleCastButton().frame(width: 44, height: 44)
                }
            } else {
                ToolbarItem(placement: .principal) {
                    BrowserAddressField(tab: tab).id(tab.id)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    GoogleCastButton().frame(width: 44, height: 44)
                }
            }
            #else
            ToolbarItem(placement: .principal) {
                BrowserAddressField(tab: tab).id(tab.id)
            }
            ToolbarItem(placement: .topBarTrailing) {
                GoogleCastButton().frame(width: 44, height: 44)
            }
            #endif
        }
        // FocusState did not report focus for a field in the navigation bar on iOS 26.5, so follow the
        // system's editing notifications. Panel searches and the system find bar have text fields too.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            if Self.isAddressField(note.object) { tab.isEditingAddress = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { note in
            if Self.isAddressField(note.object) { tab.endAddressEditing() }
        }
        .onChange(of: tab) { old, new in
            old.endAddressEditing()
            old.dismissFind()
            new.endAddressEditing()
        }
    }

    /// The address is the only native text field in the app with a URL keyboard.
    static func isAddressField(_ object: Any?) -> Bool {
        (object as? UITextField)?.keyboardType == .URL
    }

    private var siteMenu: some View {
        Menu {
            Button(
                tab.protectionEnabled ? "Reload with protection off for this site" : "Restore protection for this site",
                systemImage: tab.protectionEnabled ? "shield.slash" : "shield.checkered",
                action: tab.toggleProtection
            )
            Button(
                tab.desktop ? "Request Mobile Website" : "Request Desktop Website",
                systemImage: tab.desktop ? "iphone" : "desktopcomputer",
                action: tab.toggleDesktop
            )
            Button("Allow pop-ups for this site", systemImage: "rectangle.stack.badge.plus", action: tab.allowPopups)
            // The start page has nothing to find or share.
            if let url = tab.shareableURL {
                Section {
                    Button("Find on Page", systemImage: "text.magnifyingglass", action: tab.findOnPage)
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Copy Link", systemImage: "doc.on.doc") { tab.copyAddress() }
                }
            }
        } label: {
            Label(
                isProtected ? "Protection on" : "Protection off",
                systemImage: isProtected ? "shield.checkered" : "shield.slash"
            )
            .labelStyle(.iconOnly)
        }
        .tint(isProtected ? Color.accentColor : Color.orange)
    }

    /// Below the page rather than over it, so a message never hides page content.
    @ViewBuilder
    private var statusMessages: some View {
        if let error = tab.errorMessage ?? tab.protectionError {
            Label {
                Text(error).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.bar)
            .accessibilityAddTraits(.updatesFrequently)
        }
        if tab.blockedPopups > 0 {
            HStack {
                Label("Blocked \(tab.blockedPopups) pop-up attempts.", systemImage: "hand.raised.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Allow for site", action: tab.allowPopups)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var startPage: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: tab.isPrivate ? "hand.raised.fill" : "play.tv.fill")
                        .font(.largeTitle)
                        .imageScale(.large)
                        .foregroundStyle(tab.isPrivate ? Color.purple : Color.accentColor)
                        .accessibilityHidden(true)
                    Text(tab.isPrivate ? "Private Browsing" : "Browse to find video")
                        .font(.title2.bold())
                    Text(
                        tab.isPrivate
                            ? "Private tabs keep history, cookies, and queues out of saved storage."
                            : "Open an authorized video page. Detected sources appear in Media. Session-bound and encrypted players may require their original player."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            // Samples are not private, so a private tab does not offer them.
            if !tab.isPrivate {
                Section {
                    Button("Play Sample Video", systemImage: "play.circle.fill", action: onPlaySample)
                    Button("Try a Simulated TV", systemImage: "appletv.fill", action: onTrySimulatedTV)
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Try playback and the Apple TV steps on this device. Works offline.")
                }
            }
            Section {
                featureRow(
                    icon: "shield.checkered",
                    tint: .green,
                    title: "Built-in Content Protection",
                    detail: "Blocks intrusive pop-ups and clutter while letting you toggle per-site protection anytime."
                )
                featureRow(
                    icon: "sparkles.tv",
                    tint: .blue,
                    title: "Instant Media Discovery",
                    detail: "Playable HLS and MP4 streams surface in Media with quality and source details."
                )
                featureRow(
                    icon: "rectangle.split.2x2.fill",
                    tint: .indigo,
                    title: "AirPlay, Cast & Apple TV Multiview",
                    detail: "Send streams to AirPlay, Google Cast, or up to four live tiles on OpenScreen for Apple TV."
                )
            }
        }
        .listStyle(.insetGrouped)
    }

    private func featureRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The toolbar's address field. Reload sits inside it, because a small phone's bar has no room for both.
private struct BrowserAddressField: View {
    @Bindable var tab: BrowserTab

    var body: some View {
        HStack(spacing: 6) {
            if tab.isPrivate {
                Image(systemName: "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(.purple)
                    .accessibilityHidden(true)
            }
            TextField("Website address", text: $tab.address, prompt: Text("Enter website address"))
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { tab.loadAddress() }
                .accessibilityLabel("Website address")
            if !tab.isEditingAddress {
                Button(tab.isLoading ? "Stop" : "Reload", systemImage: tab.isLoading ? "xmark" : "arrow.clockwise") {
                    if tab.isLoading { tab.stopLoading() }
                    else { tab.webView.reload() }
                }
                .modifier(AddressFieldButton())
            } else if !tab.address.isEmpty {
                Button("Clear address", systemImage: "xmark.circle.fill") { tab.address = "" }
                    .foregroundStyle(.secondary)
                    .modifier(AddressFieldButton())
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 36)
        .background(.fill.tertiary, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("addressBar")
        // The bar sizes a title view from its ideal width and then shrinks it to the space between the
        // buttons, so a wide ideal fills an iPad's bar and still fits a phone's.
        .frame(minWidth: 120, idealWidth: 600, maxWidth: 600)
    }
}

private struct AddressFieldButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(minWidth: 32, minHeight: 36)
            .contentShape(.rect)
    }
}
