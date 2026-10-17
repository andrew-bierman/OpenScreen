import SwiftUI

struct BrowserPageView: View {
    @Bindable var tab: BrowserTab

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Website address", text: $tab.address)
                    .textContentType(.URL).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(tab.loadAddress)
                    .accessibilityLabel("Website address")
                Button("Go", systemImage: "arrow.right", action: tab.loadAddress).labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                Button("Reload", systemImage: "arrow.clockwise") { tab.webView.reload() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                Menu {
                    Button(tab.protectionEnabled ? "Reload with protection off for this site" : "Restore protection for this site", action: tab.toggleProtection)
                    Button(tab.desktop ? "Request Mobile Website" : "Request Desktop Website", action: tab.toggleDesktop)
                    Button("Allow pop-ups for this site", action: tab.allowPopups)
                } label: {
                    Label(tab.protectionEnabled && tab.protectionReady ? "Protection on" : "Protection off", systemImage: tab.protectionEnabled && tab.protectionReady ? "shield.checkered" : "shield.slash")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
            .padding()
            if let error = tab.errorMessage ?? tab.protectionError { Text(error).font(.callout).padding(.horizontal).accessibilityAddTraits(.updatesFrequently) }
            if tab.blockedPopups > 0 {
                HStack {
                    Text("Blocked \(tab.blockedPopups) pop-up attempts.").font(.callout)
                    Button("Allow for site", action: tab.allowPopups)
                }.padding()
            }
            ZStack {
                BrowserWebView(tab: tab).id(tab.id)
                if tab.webView.url == nil {
                    ContentUnavailableView("Browse to find video", systemImage: "play.rectangle", description: Text("Open an authorized video page. Detected sources appear in Media. Session-bound and encrypted players may require their original player."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                }
            }
        }
    }
}
