import SwiftUI

struct BrowserPageView: View {
    @Bindable var tab: BrowserTab
    @FocusState private var addressFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            addressChrome
            if tab.isLoading && tab.estimatedProgress > 0 && tab.estimatedProgress < 1 {
                ProgressView(value: tab.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .frame(height: 2)
                    .accessibilityHidden(true)
            }
            if let error = tab.errorMessage ?? tab.protectionError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if tab.blockedPopups > 0 {
                HStack(spacing: 12) {
                    Label("Blocked \(tab.blockedPopups) pop-up attempts.", systemImage: "hand.raised.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Allow for site", action: tab.allowPopups)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            ZStack {
                BrowserWebView(tab: tab).id(tab.id)
                if tab.webView.url == nil {
                    startPage
                }
            }
        }
    }

    private var addressChrome: some View {
        HStack(spacing: 6) {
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
            } label: {
                Label(
                    tab.protectionEnabled && tab.protectionReady ? "Protection on" : "Protection off",
                    systemImage: tab.protectionEnabled && tab.protectionReady ? "shield.checkered" : "shield.slash"
                )
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(tab.protectionEnabled && tab.protectionReady ? Color.accentColor : Color.orange)
                .frame(minWidth: 44, minHeight: 44)
            }

            if tab.isPrivate {
                Image(systemName: "hand.raised.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
                    .accessibilityHidden(true)
            }

            TextField("Website address", text: $tab.address, prompt: Text("Search or enter website"))
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit {
                    addressFocused = false
                    tab.loadAddress()
                }
                .accessibilityLabel("Website address")

            if addressFocused && !tab.address.isEmpty {
                Button("Clear address", systemImage: "xmark.circle.fill") {
                    tab.address = ""
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, minHeight: 44)
            }

            Button("Go", systemImage: "arrow.right.circle.fill", action: {
                addressFocused = false
                tab.loadAddress()
            })
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(tab.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.45) : Color.accentColor)
            .frame(minWidth: 44, minHeight: 44)

            Button(tab.isLoading ? "Stop" : "Reload", systemImage: tab.isLoading ? "xmark" : "arrow.clockwise") {
                if tab.isLoading { tab.webView.stopLoading() }
                else { tab.webView.reload() }
            }
            .labelStyle(.iconOnly)
            .font(.body.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 6)
        .background(addressBarFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    addressFocused
                        ? Color.accentColor.opacity(0.65)
                        : (colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)),
                    lineWidth: addressFocused ? 1.5 : 0.75
                )
        }
        .shadow(color: colorScheme == .dark ? .clear : Color.black.opacity(0.04), radius: 8, x: 0, y: 2)
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var addressBarFill: Color {
        if tab.isPrivate {
            return colorScheme == .dark
                ? Color(red: 0.16, green: 0.13, blue: 0.22)
                : Color(red: 0.94, green: 0.92, blue: 0.98)
        }
        return colorScheme == .dark ? Color(white: 0.14) : Color(red: 0.95, green: 0.95, blue: 0.97)
    }

    private var startPage: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22)
                            .fill(
                                LinearGradient(
                                    colors: tab.isPrivate
                                        ? [Color.purple.opacity(0.85), Color.indigo]
                                        : [Color.blue, Color.cyan.opacity(0.85)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 76, height: 76)
                            .shadow(color: (tab.isPrivate ? Color.purple : Color.blue).opacity(0.28), radius: 16, y: 8)
                        Image(systemName: tab.isPrivate ? "hand.raised.fill" : "play.tv.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)

                    Text(tab.isPrivate ? "Private Browsing" : "Browse to find video")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)

                    Text(
                        tab.isPrivate
                            ? "Private tabs keep history, cookies, and queues out of saved storage."
                            : "Open an authorized video page. Detected sources appear in Media. Session-bound and encrypted players may require their original player."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                }
                .padding(.top, 36)

                VStack(spacing: 12) {
                    featureCard(
                        icon: "shield.checkered",
                        tint: .green,
                        title: "Built-in Content Protection",
                        detail: "Blocks intrusive pop-ups and clutter while letting you toggle per-site protection anytime."
                    )
                    featureCard(
                        icon: "sparkles.tv",
                        tint: .blue,
                        title: "Instant Media Discovery",
                        detail: "Playable HLS and MP4 streams surface in Media with quality and source details."
                    )
                    featureCard(
                        icon: "rectangle.split.2x2.fill",
                        tint: .indigo,
                        title: "AirPlay, Cast & Apple TV Multiview",
                        detail: "Send streams to AirPlay, Google Cast, or up to four live tiles on OpenScreen for Apple TV."
                    )
                }
                .frame(maxWidth: 520)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(colorScheme == .dark ? Color.black : Color(red: 0.96, green: 0.96, blue: 0.98))
    }

    private func featureCard(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(colorScheme == .dark ? Color(white: 0.12) : Color.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06), lineWidth: 0.5)
        }
        .shadow(color: colorScheme == .dark ? .clear : Color.black.opacity(0.04), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
    }
}
