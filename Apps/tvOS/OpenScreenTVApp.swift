import SwiftUI
import AVKit

@main
struct OpenScreenTVApp: App {
    @State private var host = ReceiverHost()
    @State private var forgetQuestion: TVQuestion?

    var body: some Scene {
        WindowGroup {
            ZStack {
                ambientBackdrop
                if host.multiview.isActive {
                    MultiviewGrid(playback: host.multiview, onExit: { host.executeLocal(.exitMultiview) })
                        .padding(.horizontal, 48)
                        .padding(.vertical, 36)
                } else if host.isPlayingDemo {
                    demoStage
                } else if host.hasMedia {
                    VStack(spacing: 16) {
                        ZStack(alignment: .bottom) {
                            VideoPlayer(player: host.player)
                                .clipShape(RoundedRectangle(cornerRadius: 24))
                                .accessibilityIdentifier("receiverVideoPlayer")
                            if let subtitle = host.activeSubtitleText {
                                Text(subtitle)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                                    .padding(.bottom, 48)
                                    .accessibilityIdentifier("receiverSubtitleOverlay")
                            }
                        }
                        if !host.pairedDevices.isEmpty {
                            HStack {
                                if host.connectionMessage != "Ready to connect" {
                                    Label(host.connectionMessage, systemImage: "checkmark.shield.fill")
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                pairedPhonesMenu
                            }
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(40)
                } else {
                    readyStage
                }
            }
            // The backdrop is always dark, so primary text must not turn black under the light appearance.
            .preferredColorScheme(.dark)
            .task { host.start() }
            .background {
                // Outside the Menu, which closes and would take the question with it.
                TVQuestionPresenter(question: forgetQuestion ?? approvalQuestion)
                    .frame(width: 0, height: 0)
            }
        }
    }

    private var ambientBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.07, blue: 0.12),
                    Color(red: 0.03, green: 0.04, blue: 0.07)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.blue.opacity(0.22), Color.indigo.opacity(0.08), .clear],
                center: .top,
                startRadius: 40,
                endRadius: 900
            )
        }
        .ignoresSafeArea()
    }

    private var readyStage: some View {
        VStack(spacing: 36) {
            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.blue.opacity(0.32), Color.indigo.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 144, height: 144)
                        .overlay {
                            Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
                        }
                    Image(systemName: "play.tv.fill")
                        .font(.system(size: 58, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

                VStack(spacing: 12) {
                    Text("OpenScreen")
                        .font(.system(size: 58, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)

                    Text("Ready to connect")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("Choose this TV in OpenScreen on your iPhone or iPad. Approve the first connection here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 780)
                }

                statusPill
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 52)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 36))
            .overlay {
                RoundedRectangle(cornerRadius: 36)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("receiverReadyScreen")

            HStack(spacing: 24) {
                Button("Play Sample Video", systemImage: "play.fill") { host.playDemo() }
                    .accessibilityHint("Plays a sample video stored in the app")
                Button("Try Multiview", systemImage: "rectangle.grid.2x2") { host.playMultiviewDemo() }
                    .accessibilityHint("Plays four sample videos stored in the app")
                if host.approvalServer?.isAdvertised != true {
                    Button("Try again") { host.retryDiscovery() }
                }
                if !host.pairedDevices.isEmpty {
                    pairedPhonesMenu
                }
            }
        }
        .padding(48)
    }

    /// Samples can play with no phone connected, so every control is on the TV.
    private var demoStage: some View {
        VStack(spacing: 20) {
            MultiviewVideoSurface(player: host.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 24))
            HStack(spacing: 20) {
                Button("Play", systemImage: "play.fill") { host.executeLocal(.play) }
                Button("Pause", systemImage: "pause.fill") { host.executeLocal(.pause) }
                Button("Restart", systemImage: "arrow.counterclockwise") { host.executeLocal(.retryCurrent) }
                Button("Exit Demo", systemImage: "xmark") { host.executeLocal(.stop) }
                    .accessibilityHint("Stops the sample and returns to the ready screen")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .frame(maxWidth: .infinity)
            .focusSection()
        }
        .padding(40)
        .onExitCommand { host.executeLocal(.stop) }
    }

    private var statusPill: some View {
        let isReady = host.approvalServer?.isAdvertised == true
        let message = host.connectionMessage == "Ready to connect"
            ? (isReady ? "Discoverable on your local Wi-Fi" : "Starting local discovery…")
            : host.connectionMessage
        return HStack(spacing: 10) {
            Circle()
                .fill(isReady ? Color.green : Color.orange)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    private var approvalQuestion: TVQuestion? {
        host.approvalServer?.pending.map { request in
            TVQuestion(
                id: request.id,
                title: "Allow this phone?",
                message: "Allow \(request.name) to control playback on this TV? Only approve a request you just started.",
                safe: .init(title: "Decline") { host.approvalServer?.declinePending(requestID: request.id) },
                other: .init(title: "Allow") { host.approvalServer?.approvePending(requestID: request.id) }
            )
        }
    }

    private func askToForget(_ phones: [TrustedDevice]) {
        let names = phones.map(\.name).formatted(.list(type: .and))
        let isOne = phones.count == 1
        forgetQuestion = TVQuestion(
            id: UUID(),
            title: isOne ? "Forget this phone?" : "Forget all phones?",
            message: "\(names) will disconnect and must be approved again on this TV.",
            safe: .init(title: "Cancel") { forgetQuestion = nil },
            other: .init(title: isOne ? "Forget Phone" : "Forget All", isDestructive: true) {
                forgetQuestion = nil
                if isOne { host.forgetPhone(phones[0].fingerprint) } else { host.forgetAllPhones() }
            }
        )
    }

    private var pairedPhonesMenu: some View {
        Menu("Paired phones") {
            ForEach(host.pairedDevices) { phone in
                Button("Forget \(phone.name) (\(phone.fingerprint.prefix(6).uppercased()))", role: .destructive) {
                    askToForget([phone])
                }
            }
            Button("Forget all phones", role: .destructive) { askToForget(host.pairedDevices) }
        }
    }
}
