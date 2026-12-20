import AVFoundation

/// Reloads an item that never leaves its loading state.
///
/// On tvOS 26.5, when a live playlist takes longer than its target duration to arrive, AVPlayer
/// refetches it, receives the same content, and then waits forever without reporting an error.
/// Loading the same URL again recovers. The attempts are bounded so that a slow but working
/// source is eventually left to finish.
@MainActor
final class StalledLoadRecovery {
    private var task: Task<Void, Never>?

    /// Call after starting an item. `reload` must replace the player's item with a new one.
    func watch(_ player: AVPlayer, after delays: [Duration] = [.seconds(10), .seconds(20)], reload: @escaping @MainActor () -> Void) {
        task?.cancel()
        guard var item = player.currentItem else { return }
        task = Task { [weak player] in
            for delay in delays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let player, player.currentItem === item, item.status == .unknown else { return }
                let wasPaused = player.timeControlStatus == .paused
                reload()
                if wasPaused { player.pause() }
                guard let replacement = player.currentItem else { return }
                item = replacement
            }
        }
    }

    func cancel() { task?.cancel(); task = nil }
}
