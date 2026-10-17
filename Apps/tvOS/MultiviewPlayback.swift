import AVFoundation
import Observation

@MainActor @Observable
final class MultiviewPlayback {
    static let limit = 4
    private(set) var tiles: [MultiviewTile] = []
    private(set) var audioFocusID: UUID?
    private(set) var expandedTileID: UUID?
    private(set) var notice: String?
    var isActive: Bool { !tiles.isEmpty }

    func add(url: URL, title: String, primary: MultiviewTile?) {
        guard !tiles.contains(where: { $0.url == url }), !(tiles.isEmpty && primary?.url == url) else {
            notice = "This exact source is already in Multiview."; return
        }
        let initialCount = tiles.isEmpty && primary != nil ? 1 : tiles.count
        guard initialCount < Self.limit else { notice = "Multiview supports up to four streams. Remove a stream first."; return }
        if tiles.isEmpty, let primary { tiles.append(primary); audioFocusID = primary.id }
        let tile = MultiviewTile(url: url, title: title)
        tile.player.isMuted = true
        tiles.append(tile)
        tile.retry()
        if audioFocusID == nil { focusAudio(tile.id) }
        notice = nil
    }
    func focusAudio(_ id: UUID) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        tiles.forEach { $0.player.isMuted = true }
        audioFocusID = id
        tiles.first(where: { $0.id == id })?.player.isMuted = false
    }
    func expand(_ id: UUID) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        expandedTileID = id
    }
    func restoreGrid() { expandedTileID = nil }
    func retry(_ id: UUID) { tiles.first(where: { $0.id == id })?.retry() }
    func remove(_ id: UUID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].stop(); tiles.remove(at: index)
        if expandedTileID == id { expandedTileID = nil }
        if audioFocusID == id {
            audioFocusID = nil
            if let first = tiles.first { focusAudio(first.id) }
        }
        notice = nil
    }
    func play() { tiles.forEach { $0.player.play() } }
    func pause() { tiles.forEach { $0.player.pause() } }
    func exit(preservingQueuePlayer: Bool) {
        for tile in tiles {
            if preservingQueuePlayer && tile.usesQueuePlayer { tile.player.isMuted = false }
            else { tile.stop() }
        }
        tiles = []; audioFocusID = nil; expandedTileID = nil; notice = nil
    }
    func statuses() -> [ReceiverTileStatus] {
        tiles.map { tile in
            let status = ReceiverPlaybackStatus.observe(tile.player)
            return ReceiverTileStatus(id: tile.id, title: tile.title, phase: status.phase, message: status.message, hasAudio: tile.id == audioFocusID)
        }
    }
}
