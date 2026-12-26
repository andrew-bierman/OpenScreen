import AVFoundation
import CastCore
import Foundation

@MainActor
final class MultiviewTile: Identifiable {
    let id: UUID
    let url: URL
    let title: String
    let player: AVPlayer
    let usesQueuePlayer: Bool
    let isPrivate: Bool
    private let recovery = StalledLoadRecovery()
    init(id: UUID = UUID(), url: URL, title: String, player: AVPlayer = AVPlayer(), usesQueuePlayer: Bool = false, isPrivate: Bool = false) {
        self.id = id; self.url = url; self.title = title; self.player = player; self.usesQueuePlayer = usesQueuePlayer
        self.isPrivate = isPrivate
    }
    func retry() {
        load()
        recovery.watch(player) { [weak self] in self?.load() }
    }
    private func load() {
        player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: url)))
        player.play()
    }
    func stop() { recovery.cancel(); player.pause(); player.replaceCurrentItem(with: nil) }
}
