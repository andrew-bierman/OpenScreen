import Foundation

/// Privacy-safe persisted representation of a single non-private queued media item.
/// Signed query tokens are never surfaced in `description` or `debugDescription`.
public struct PersistedQueueItem: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: URL
    public let pageURL: URL
    public let title: String
    public let kind: MediaKind
    public let source: String
    public let height: Int?
    public let discoveredAt: Date
    public let expiresAt: Date?

    public var safeDescription: String { SafeURL.display(url) }
    public var description: String { "\(safeDescription) [\(kind.rawValue)]" }
    public var debugDescription: String { description }

    public init(
        url: URL,
        pageURL: URL,
        title: String,
        kind: MediaKind,
        source: String = "Page video",
        height: Int? = nil,
        discoveredAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.url = url
        self.pageURL = pageURL
        self.title = title
        self.kind = kind
        self.source = source
        self.height = height
        self.discoveredAt = discoveredAt
        self.expiresAt = expiresAt
    }
}

/// Versioned snapshot of non-private, non-expired `PlaybackQueue` items.
public struct PersistedQueueSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let savedAt: Date
    public let items: [PersistedQueueItem]

    public init(schemaVersion: Int = QueuePersistencePolicy.currentSchemaVersion, savedAt: Date, items: [PersistedQueueItem]) {
        self.schemaVersion = schemaVersion
        self.savedAt = savedAt
        self.items = items
    }
}

/// Outcome returned when decoding a persisted queue snapshot.
public struct QueueRestoreResult: Equatable, Sendable {
    public let items: [MediaCandidate]
    public let droppedExpiredCount: Int
    public let droppedCorruptCount: Int
    public let recoveredFromUnknownSchema: Bool

    public init(
        items: [MediaCandidate],
        droppedExpiredCount: Int,
        droppedCorruptCount: Int,
        recoveredFromUnknownSchema: Bool
    ) {
        self.items = items
        self.droppedExpiredCount = droppedExpiredCount
        self.droppedCorruptCount = droppedCorruptCount
        self.recoveredFromUnknownSchema = recoveredFromUnknownSchema
    }
}

/// Privacy-safe encoder/decoder policy for persisting `PlaybackQueue` across launches.
///
/// Invariants:
/// 1. Items with `isPrivate == true` are strictly excluded and never written to disk.
/// 2. Signed URLs whose `SourceExpiry` (or stored `expiresAt`) has elapsed are dropped on both save and restore.
/// 3. Persisted item depth and total encoded JSON byte size are strictly bounded.
/// 4. Corrupted items or unknown schema versions degrade gracefully without discarding valid items.
public struct QueuePersistencePolicy: Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultMaxItems = 50
    public static let defaultMaxEncodedBytes = 64 * 1024
    public static let defaultMaxItemAge: TimeInterval = 7 * 24 * 60 * 60

    public let maxItems: Int
    public let maxEncodedBytes: Int
    public let maxItemAge: TimeInterval?

    private final class LockedCoders: @unchecked Sendable {
        private let lock = NSLock()
        private let encoder: JSONEncoder = {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.sortedKeys]
            return enc
        }()
        private let decoder: JSONDecoder = {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return dec
        }()

        func encode(_ snapshot: PersistedQueueSnapshot) throws -> Data {
            lock.lock()
            defer { lock.unlock() }
            return try encoder.encode(snapshot)
        }

        func decodeLossy(_ data: Data) throws -> LossySnapshot {
            lock.lock()
            defer { lock.unlock() }
            return try decoder.decode(LossySnapshot.self, from: data)
        }
    }

    private static let coders = LockedCoders()

    public init(
        maxItems: Int = defaultMaxItems,
        maxEncodedBytes: Int = defaultMaxEncodedBytes,
        maxItemAge: TimeInterval? = defaultMaxItemAge
    ) {
        self.maxItems = max(1, maxItems)
        self.maxEncodedBytes = max(256, maxEncodedBytes)
        if let maxItemAge, maxItemAge.isFinite, maxItemAge > 0 {
            self.maxItemAge = maxItemAge
        } else {
            self.maxItemAge = nil
        }
    }

    /// Builds a privacy-safe, expiry-filtered snapshot from `queue`.
    public func snapshot(from queue: PlaybackQueue, now: Date = Date()) -> PersistedQueueSnapshot {
        var persisted: [PersistedQueueItem] = []
        persisted.reserveCapacity(min(queue.items.count, maxItems))
        var seen: Set<String> = []
        seen.reserveCapacity(min(queue.items.count, maxItems))

        for candidate in queue.items {
            guard !candidate.isPrivate else { continue }
            guard SafeURL.isNetworkMedia(candidate.url), SafeURL.isNetworkMedia(candidate.pageURL) else { continue }
            let declaredExpiry = SourceExpiry.declared(in: candidate.url)
            if let declaredExpiry, declaredExpiry <= now { continue }
            guard seen.insert(candidate.id).inserted else { continue }

            persisted.append(
                PersistedQueueItem(
                    url: candidate.url,
                    pageURL: candidate.pageURL,
                    title: candidate.title,
                    kind: candidate.kind,
                    source: candidate.source,
                    height: candidate.height,
                    discoveredAt: now,
                    expiresAt: declaredExpiry
                )
            )
            if persisted.count >= maxItems { break }
        }

        return PersistedQueueSnapshot(
            schemaVersion: Self.currentSchemaVersion,
            savedAt: now,
            items: persisted
        )
    }

    /// Encodes `queue` into bounded JSON `Data`, trimming trailing items if needed to stay within `maxEncodedBytes`.
    public func encode(queue: PlaybackQueue, now: Date = Date()) -> Data? {
        let base = snapshot(from: queue, now: now)
        if let fullData = try? Self.coders.encode(base), fullData.count <= maxEncodedBytes {
            return fullData
        }

        // Binary-search the longest prefix of `base.items` that fits inside `maxEncodedBytes`.
        var low = 0
        var high = base.items.count
        var bestData: Data?
        while low <= high {
            let mid = low + (high - low) / 2
            let trimmed = PersistedQueueSnapshot(
                schemaVersion: base.schemaVersion,
                savedAt: base.savedAt,
                items: Array(base.items.prefix(mid))
            )
            if let encoded = try? Self.coders.encode(trimmed), encoded.count <= maxEncodedBytes {
                bestData = encoded
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return bestData
    }

    /// Decodes a persisted snapshot, recovering valid items even if individual entries are corrupted
    /// or the schema version is unrecognized.
    public func decode(_ data: Data, now: Date = Date()) -> QueueRestoreResult {
        guard !data.isEmpty else {
            return QueueRestoreResult(items: [], droppedExpiredCount: 0, droppedCorruptCount: 0, recoveredFromUnknownSchema: false)
        }
        guard data.count <= maxEncodedBytes * 2,
              let raw = try? Self.coders.decodeLossy(data) else {
            return QueueRestoreResult(items: [], droppedExpiredCount: 0, droppedCorruptCount: 1, recoveredFromUnknownSchema: false)
        }

        let unknownSchema = raw.schemaVersion != Self.currentSchemaVersion
        guard let rawItems = raw.items else {
            return QueueRestoreResult(
                items: [],
                droppedExpiredCount: 0,
                droppedCorruptCount: 1,
                recoveredFromUnknownSchema: unknownSchema
            )
        }

        var restored: [MediaCandidate] = []
        restored.reserveCapacity(min(rawItems.count, maxItems))
        var seen: Set<String> = []
        var droppedExpired = 0
        var droppedCorrupt = 0

        for entry in rawItems {
            guard let item = entry.item else {
                droppedCorrupt += 1
                continue
            }

            let effectiveExpiry = earliestExpiry(stored: item.expiresAt, declared: SourceExpiry.declared(in: item.url))
            if let effectiveExpiry, effectiveExpiry <= now {
                droppedExpired += 1
                continue
            }
            if let maxItemAge, now.timeIntervalSince(item.discoveredAt) > maxItemAge {
                droppedExpired += 1
                continue
            }

            guard let candidate = try? MediaCandidate(
                url: item.url,
                pageURL: item.pageURL,
                title: item.title,
                kind: item.kind,
                source: item.source,
                height: item.height,
                isPrivate: false
            ) else {
                droppedCorrupt += 1
                continue
            }

            if seen.insert(candidate.id).inserted {
                restored.append(candidate)
                if restored.count >= maxItems { break }
            }
        }

        return QueueRestoreResult(
            items: restored,
            droppedExpiredCount: droppedExpired,
            droppedCorruptCount: droppedCorrupt,
            recoveredFromUnknownSchema: unknownSchema
        )
    }

    /// Convenience helper returning both a populated `PlaybackQueue` (in `.idle` phase) and the restore audit.
    public func restoreQueue(from data: Data, now: Date = Date()) -> (queue: PlaybackQueue, result: QueueRestoreResult) {
        let result = decode(data, now: now)
        var queue = PlaybackQueue()
        for item in result.items {
            queue.enqueue(item)
        }
        return (queue, result)
    }

    private func earliestExpiry(stored: Date?, declared: Date?) -> Date? {
        switch (stored, declared) {
        case (let a?, let b?): return min(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }
}

private struct LossyQueueItem: Decodable {
    let item: PersistedQueueItem?

    init(from decoder: Decoder) throws {
        // Never re-throw on malformed entries so sibling valid items are preserved.
        item = try? PersistedQueueItem(from: decoder)
    }
}

private struct LossySnapshot: Decodable {
    let schemaVersion: Int?
    let savedAt: Date?
    let items: [LossyQueueItem]?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case savedAt
        case items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try? container.decode(Int.self, forKey: .schemaVersion)
        savedAt = try? container.decode(Date.self, forKey: .savedAt)
        items = try? container.decode([LossyQueueItem].self, forKey: .items)
    }
}
