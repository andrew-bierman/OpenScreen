import CastCore
import Foundation

/// Persists public, non-expired `PlaybackQueue` items via `QueuePersistencePolicy`.
///
/// Private items and expired signed URLs are excluded by `QueuePersistencePolicy`.
/// Under XCTest and fixture UI-test launches, `.defaultStore` resolves to an isolated ephemeral
/// store so automated test runs never bleed state into one another.
@MainActor
final class PlaybackQueueStore {
    static let storageKey = "openscreen.playback.queue.v1"

    private let defaults: UserDefaults?
    private let policy: QueuePersistencePolicy

    init(defaults: UserDefaults?, policy: QueuePersistencePolicy = QueuePersistencePolicy()) {
        self.defaults = defaults
        self.policy = policy
    }

    static var defaultStore: PlaybackQueueStore {
        let info = ProcessInfo.processInfo
        if info.environment["XCTestConfigurationFilePath"] != nil
            || info.arguments.contains("--fixture-url") {
            return PlaybackQueueStore(defaults: nil)
        }
        return PlaybackQueueStore(defaults: .standard)
    }

    func save(_ queue: PlaybackQueue, now: Date = Date()) {
        guard let defaults else { return }
        let snapshot = policy.snapshot(from: queue, now: now)
        if snapshot.items.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = policy.encode(queue: queue, now: now) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    func restore(now: Date = Date()) -> QueueRestoreResult {
        guard let defaults, let data = defaults.data(forKey: Self.storageKey) else {
            return QueueRestoreResult(
                items: [],
                droppedExpiredCount: 0,
                droppedCorruptCount: 0,
                recoveredFromUnknownSchema: false
            )
        }
        return policy.decode(data, now: now)
    }

    func clear() {
        defaults?.removeObject(forKey: Self.storageKey)
    }
}
