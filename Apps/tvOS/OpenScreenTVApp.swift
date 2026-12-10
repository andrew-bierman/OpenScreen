import SwiftUI
import AVKit

@main
struct OpenScreenTVApp: App {
    @State private var host = ReceiverHost()
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 24) {
                if host.multiview.isActive {
                    MultiviewGrid(playback: host.multiview, onExit: { host.execute(.exitMultiview) })
                } else {
                    Text("OpenScreen").font(.largeTitle)
                    if host.hasMedia {
                        VideoPlayer(player: host.player)
                            .accessibilityIdentifier("receiverVideoPlayer")
                    } else {
                        ContentUnavailableView("Ready to connect", systemImage: "tv", description: Text("Choose this TV in OpenScreen on your iPhone or iPad. Approve the first connection here."))
                            .accessibilityIdentifier("receiverReadyScreen")
                    }
                    if host.connectionMessage != "Ready to connect" {
                        Text(host.connectionMessage).font(.headline)
                    }
                    if host.approvalServer?.isAdvertised != true {
                        Button("Try again") { host.retryDiscovery() }
                    }
                    if !host.pairedDevices.isEmpty {
                        Menu("Paired phones") {
                            ForEach(host.pairedDevices) { phone in
                                Button("Forget \(phone.name) (\(phone.fingerprint.prefix(6).uppercased()))", role: .destructive) { host.forgetPhone(phone.fingerprint) }
                            }
                            Button("Forget all phones", role: .destructive) { host.forgetAllPhones() }
                        }
                    }
                }
            }
            .padding(40)
            .task { host.start() }
            .background {
                TVApprovalPresenter(request: host.approvalServer?.pending,
                    onAllow: { host.approvalServer?.approvePending(requestID: $0) },
                    onDecline: { host.approvalServer?.declinePending(requestID: $0) })
                    .frame(width: 0, height: 0)
            }
        }
    }
}
