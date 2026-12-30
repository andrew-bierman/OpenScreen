import AVFoundation
import SwiftUI
import UIKit

struct MultiviewVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "multiviewVideoSurface"
        view.accessibilityLabel = "Video"
        return view
    }
    func updateUIView(_ view: PlayerSurfaceView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
    static func dismantleUIView(_ view: PlayerSurfaceView, coordinator: ()) { view.playerLayer.player = nil }
}

final class PlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override var accessibilityValue: String? {
        get { playerLayer.isReadyForDisplay ? "Video ready" : "Waiting for video" }
        set {}
    }
}
