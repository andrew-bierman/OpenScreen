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
                    VideoPlayer(player: host.player)
                    Text(host.message).font(.headline)
                    if !host.code.isEmpty {
                        Text("Enter this code on your phone").font(.title2)
                        Text(host.code).font(.title2.monospaced())
                        Text("Expires in ten minutes. Keep this code private.")
                    }
                    HStack {
                        Button("New pairing code") { host.start() }
                        Button("Revoke pairing") { host.revoke() }
                    }
                }
            }
            .padding(40)
            .task { host.start() }
        }
    }
}
