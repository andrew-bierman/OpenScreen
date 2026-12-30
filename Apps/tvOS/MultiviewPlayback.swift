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
    var audioFocusTile: MultiviewTile? { audioFocusID.flatMap { id in tiles.first { $0.id == id } } }
    var expandedTile: MultiviewTile? { expandedTileID.flatMap { id in tiles.first { $0.id == id } } }
    func tileIndex(of id: UUID) -> Int? { tiles.firstIndex { $0.id == id } }
    /// True after the user paused every tile (`pause()`); cleared by `play()` and by a fresh Multiview.
    private(set) var isUserPaused = false
    /// Re-check times after a layout change. Overridable so tests need not wait seconds.
    var resumeChecks: [Duration] = [.milliseconds(300), .milliseconds(700), .seconds(2)]
    private var resumeTask: Task<Void, Never>?
    private var resumeGeneration = 0
    var hasPendingResumeChecks: Bool { resumeTask != nil }

    func add(url: URL, title: String, isPrivate: Bool = false, primary: MultiviewTile?) {
        guard !tiles.contains(where: { $0.url == url }), !(tiles.isEmpty && primary?.url == url) else {
            notice = "This exact source is already in Multiview."; return
        }
        let initialCount = tiles.isEmpty && primary != nil ? 1 : tiles.count
        guard initialCount < Self.limit else { notice = "Multiview supports up to four streams. Remove a stream first."; return }
        if tiles.isEmpty {
            // A pause the user made on the primary before Multiview started is their intent too.
            isUserPaused = primary.map { $0.player.currentItem != nil && $0.player.timeControlStatus == .paused } ?? false
        }
        if tiles.isEmpty, let primary { tiles.append(primary); audioFocusID = primary.id }
        let tile = MultiviewTile(url: url, title: title, isPrivate: isPrivate)
        tile.player.isMuted = true
        tiles.append(tile)
        tile.retry()
        if isUserPaused { tile.player.pause() } // "Pause all" also covers a stream added afterwards.
        if audioFocusID == nil { focusAudio(tile.id) }
        if notice != nil { notice = nil }
    }
    func focusAudio(_ id: UUID) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        if audioFocusID != id {
            audioFocusID = id
        }
        for tile in tiles {
            let shouldMute = tile.id != id
            if tile.player.isMuted != shouldMute {
                tile.player.isMuted = shouldMute
            }
        }
    }
    /// Advances audio focus to the next tile, wrapping around to the first.
    func cycleAudio() {
        guard !tiles.isEmpty else { return }
        guard let currentID = audioFocusID,
              let index = tiles.firstIndex(where: { $0.id == currentID }) else {
            focusAudio(tiles[0].id)
            return
        }
        let nextIndex = (index + 1) % tiles.count
        focusAudio(tiles[nextIndex].id)
    }
    func expand(_ id: UUID) {
        guard tiles.contains(where: { $0.id == id }), expandedTileID != id else { return }
        expandedTileID = id
        resumeUnpausedTiles()
    }
    /// Cycles fullscreen expansion to the next (or previous) stream while staying in expanded mode.
    func cycleExpanded(forward: Bool = true) {
        guard tiles.count > 1,
              let currentID = expandedTileID,
              let index = tiles.firstIndex(where: { $0.id == currentID }) else { return }
        let step = forward ? 1 : tiles.count - 1
        let nextTile = tiles[(index + step) % tiles.count]
        expand(nextTile.id)
    }
    func restoreGrid() {
        guard expandedTileID != nil else { return }
        expandedTileID = nil
        resumeUnpausedTiles()
    }
    /// Detaching and reattaching video layers on an expand or restore can leave players that the user
    /// never paused in the paused state (observed on tvOS CI: two of four tiles Paused after restore).
    /// The system pause can land after SwiftUI has rebuilt the layers, so check again a few times, then stop.
    private func resumeUnpausedTiles() {
        resumeTask?.cancel()
        resumePausedTiles()
        let checks = resumeChecks
        resumeGeneration += 1
        let generation = resumeGeneration
        resumeTask = Task { [weak self] in
            for delay in checks {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.resumePausedTiles()
            }
            if let self, self.resumeGeneration == generation { self.resumeTask = nil }
        }
    }
    private func resumePausedTiles() {
        guard !isUserPaused else { return }
        tiles.forEach { Self.resumeIfPaused($0.player) }
    }
    /// True when it asked a paused player to play again.
    @discardableResult
    static func resumeIfPaused(_ player: AVPlayer) -> Bool {
        guard let item = player.currentItem, item.status != .failed, player.timeControlStatus == .paused else { return false }
        if item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds { return false }
        player.play()
        return true
    }
    func retry(_ id: UUID) { tiles.first(where: { $0.id == id })?.retry() }
    func remove(_ id: UUID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].stop(); tiles.remove(at: index)
        if tiles.isEmpty { resumeTask?.cancel(); resumeTask = nil } else { resumeUnpausedTiles() }
        if expandedTileID == id { expandedTileID = nil }
        if audioFocusID == id {
            audioFocusID = nil
            if let first = tiles.first { focusAudio(first.id) }
        }
        if notice != nil { notice = nil }
    }
    var privateTileIDs: Set<UUID> {
        var ids: Set<UUID> = []
        for tile in tiles where tile.isPrivate {
            ids.insert(tile.id)
        }
        return ids
    }
    /// True when private tiles were removed and only the queue's own tile (or nothing) remains, so the
    /// caller must leave Multiview.
    @discardableResult
    func removePrivateTiles() -> Bool {
        var removedAny = false
        for tile in tiles where tile.isPrivate {
            removedAny = true
            // The queue player is stopped by the queue cleanup, which owns it.
            if !tile.usesQueuePlayer { tile.stop() }
            if expandedTileID == tile.id { expandedTileID = nil }
        }
        guard removedAny else { return false }
        tiles.removeAll(where: \.isPrivate)
        if let focus = audioFocusID, !tiles.contains(where: { $0.id == focus }) {
            audioFocusID = nil
            if let first = tiles.first { focusAudio(first.id) }
        }
        if notice != nil { notice = nil }
        return tiles.allSatisfy(\.usesQueuePlayer)
    }
    func play() {
        if isUserPaused { isUserPaused = false }
        tiles.forEach { $0.player.play() }
    }
    func pause() {
        if !isUserPaused { isUserPaused = true }
        resumeTask?.cancel(); resumeTask = nil
        tiles.forEach { $0.player.pause() }
    }
    func togglePlayPause() { if isUserPaused { play() } else { pause() } }
    func exit(preservingQueuePlayer: Bool) {
        if resumeTask != nil { resumeTask?.cancel(); resumeTask = nil }
        if isUserPaused { isUserPaused = false }
        if !tiles.isEmpty {
            for tile in tiles {
                if preservingQueuePlayer && tile.usesQueuePlayer { tile.player.isMuted = false }
                else { tile.stop() }
            }
            tiles = []
        }
        if audioFocusID != nil { audioFocusID = nil }
        if expandedTileID != nil { expandedTileID = nil }
        if notice != nil { notice = nil }
    }
    func statuses() -> [ReceiverTileStatus] {
        tiles.map { tile in
            let status = ReceiverPlaybackStatus.observe(tile.player)
            return ReceiverTileStatus(id: tile.id, title: tile.title, phase: status.phase, message: status.message, hasAudio: tile.id == audioFocusID)
        }
    }
}
