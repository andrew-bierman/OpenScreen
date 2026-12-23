import AVFoundation

/// Reloads a stream that is stuck without making progress.
///
/// Two stalls are covered:
/// - An item that never leaves loading (`item.status == .unknown`) is reloaded after the given
///   delays (10 s and 20 s by default). On tvOS 26.5, when a live playlist takes longer than its
///   target duration to arrive, AVPlayer refetches it, receives the same content, and then waits
///   forever without reporting an error. Loading the same URL again recovers.
/// - An item that reached `.readyToPlay` but then waits to play without its playhead advancing is
///   reloaded once it has made no progress for about 10 s. This recovers a stream that started and
///   then stalled while buffering.
///
/// Consecutive reloads are bounded (2 by default) and stop once the item makes progress or fails,
/// so a slow but working source is eventually left alone. The budget resets as soon as playback
/// progresses, so a stream that plays for a while and hiccups later can still recover. A
/// user-paused player is never reloaded for lack of progress and stays paused across a reload.
/// Recovery stops when the item is replaced externally, the player is deallocated, or `cancel()`
/// is called.
@MainActor
final class StalledLoadRecovery {
    private var task: Task<Void, Never>?

    /// Call after starting an item. `reload` must replace the player's item with a new one.
    func watch(
        _ player: AVPlayer,
        after delays: [Duration] = [.seconds(10), .seconds(20)],
        stallAfter: Duration = .seconds(10),
        pollInterval: Duration = .seconds(1),
        maxReloads: Int = 2,
        reload: @escaping @MainActor () -> Void
    ) {
        task?.cancel()
        guard var item = player.currentItem else { return }
        task = Task { [weak player] in
            let clock = ContinuousClock()
            var consecutiveReloads = 0
            var nextDelayIndex = 0
            var unknownDeadline: ContinuousClock.Instant? = delays.first.map { clock.now + $0 }
            var lastTime = Double.nan
            var lastProgress = clock.now

            while !Task.isCancelled {
                guard let player, player.currentItem === item else { return }
                let now = clock.now

                switch item.status {
                case .failed:
                    return
                case .unknown:
                    if let deadline = unknownDeadline {
                        if now >= deadline {
                            guard consecutiveReloads < maxReloads else { return }
                            consecutiveReloads += 1
                            let wasPaused = player.timeControlStatus == .paused
                            reload()
                            if wasPaused { player.pause() }
                            guard let replacement = player.currentItem else { return }
                            item = replacement
                            lastTime = .nan
                            lastProgress = clock.now
                            // Give the replacement its own load window, still within the shared
                            // consecutive-attempt budget.
                            if delays.isEmpty {
                                unknownDeadline = nil
                            } else {
                                nextDelayIndex = min(nextDelayIndex + 1, delays.count - 1)
                                unknownDeadline = clock.now + delays[nextDelayIndex]
                            }
                            continue
                        }
                    } else {
                        return
                    }
                case .readyToPlay:
                    unknownDeadline = nil
                    let seconds = player.currentTime().seconds
                    let ended = item.duration.seconds.isFinite && seconds.isFinite && seconds >= item.duration.seconds
                    if ended { return }
                    if seconds.isFinite {
                        if lastTime.isFinite {
                            if abs(seconds - lastTime) > 0.05 {
                                lastTime = seconds
                                lastProgress = now
                                consecutiveReloads = 0
                            }
                        } else {
                            lastTime = seconds
                            lastProgress = now
                        }
                    }
                    if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                        if now - lastProgress >= stallAfter {
                            guard consecutiveReloads < maxReloads else { return }
                            consecutiveReloads += 1
                            let wasPaused = player.timeControlStatus == .paused
                            reload()
                            if wasPaused { player.pause() }
                            guard let replacement = player.currentItem else { return }
                            item = replacement
                            lastTime = .nan
                            lastProgress = clock.now
                            nextDelayIndex = 0
                            unknownDeadline = delays.first.map { clock.now + $0 }
                            continue
                        }
                    } else if player.timeControlStatus == .paused {
                        // A paused (or user-paused) player must not accumulate stall time.
                        lastProgress = now
                        if seconds.isFinite { lastTime = seconds }
                    }
                @unknown default:
                    return
                }

                var wake = clock.now + pollInterval
                if let deadline = unknownDeadline, deadline < wake { wake = deadline }
                let remaining = clock.now.duration(to: wake)
                if remaining > .zero { try? await Task.sleep(for: remaining) }
            }
        }
    }

    func cancel() { task?.cancel(); task = nil }
}
