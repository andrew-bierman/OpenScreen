import AVFoundation
import SwiftUI
import UIKit

struct MultiviewVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerSurfaceView { PlayerSurfaceView() }
    func updateUIView(_ view: PlayerSurfaceView, context: Context) { view.playerLayer.player = player }
    static func dismantleUIView(_ view: PlayerSurfaceView, coordinator: ()) { view.playerLayer.player = nil }
}

final class PlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
