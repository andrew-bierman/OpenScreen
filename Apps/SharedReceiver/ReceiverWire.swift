import Foundation
import CastCore

struct ReceiverQueueEntry: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    var title: String
}

/// The part of the receiver's queue around its current item. `ReceiverStatus.queueCount` has the full length.
struct ReceiverQueueWindow: Codable, Sendable, Equatable {
    static let limit = 25
    /// Position in the whole queue of the first entry here.
    var firstIndex: Int
    var items: [ReceiverQueueEntry]

    /// The range of a queue to report: up to `limit` items, centred on the current one where possible.
    static func range(count: Int, current: Int) -> Range<Int> {
        let start = max(0, min(current - limit / 2, count - limit))
        return start..<min(count, start + limit)
    }
}

struct ReceiverSubtitleLabel: Codable, Sendable, Equatable {
    var label: String
    var language: String
}

/// The values of `ReceiverStatus.phase`, which stays text on the wire so that a new one cannot break an older app.
enum ReceiverPhase: String {
    case idle = "Idle", loading = "Loading", playing = "Playing", buffering = "Buffering"
    case paused = "Paused", ended = "Ended", failed = "Failed", multiview = "Multiview"
}

struct ReceiverStatus: Codable, Sendable, Equatable {
    var phase: String
    var position: Double = 0
    var duration: Double? = nil
    var message: String? = nil
    var queueCount: Int = 0
    var currentTitle: String? = nil
    var currentID: UUID? = nil
    var multiviewLimit: Int? = nil
    var tiles: [ReceiverTileStatus]? = nil
    var expandedTileID: UUID? = nil
    /// Present, even when empty, on a receiver that accepts `playItem`, `removeItem` and `selectSubtitle`.
    var queue: ReceiverQueueWindow? = nil
    /// Tracks of the current item, in the order that `selectSubtitle` counts them.
    var subtitles: [ReceiverSubtitleLabel]? = nil
    var selectedSubtitle: Int? = nil

    var isMultiview: Bool { tiles != nil }
    /// An older TV sends no queue, and closes the connection on `playItem`, `removeItem` and `selectSubtitle`.
    var supportsItemCommands: Bool { queue != nil }

    /// Makes the status smaller by one step, or returns false when nothing optional is left. Long titles are
    /// cut first, then the queue items farthest from the current one go, then the subtitle labels.
    mutating func shrink() -> Bool {
        var changed = false
        if let title = currentTitle {
            let shortened = Self.shortened(title)
            if shortened != title {
                currentTitle = shortened
                changed = true
            }
        }
        if let existingTiles = tiles {
            var updatedTiles: [ReceiverTileStatus]?
            for index in existingTiles.indices {
                let title = existingTiles[index].title
                let shortened = Self.shortened(title)
                if shortened != title {
                    if updatedTiles == nil { updatedTiles = existingTiles }
                    updatedTiles?[index].title = shortened
                    changed = true
                }
            }
            if let updatedTiles { tiles = updatedTiles }
        }
        if changed { return true }
        if var window = queue, !window.items.isEmpty {
            let current = window.items.firstIndex { $0.id == currentID } ?? 0
            if current > window.items.count - 1 - current {
                window.items.removeFirst()
                window.firstIndex += 1
            } else { window.items.removeLast() }
            queue = window
            return true
        }
        guard subtitles != nil else { return false }
        subtitles = nil
        selectedSubtitle = nil
        return true
    }

    /// At most 80 characters. One character can hold many bytes, so those are limited too.
    static func shortened(_ title: String) -> String {
        // UTF-8 byte count is always >= grapheme count, so <= 80 bytes guarantees <= 80 chars in O(1).
        if title.utf8.count <= 80 { return title }
        var charCount = 0
        var byteCount = 0
        var cutIndex = title.startIndex
        var index = title.startIndex
        while index < title.endIndex {
            let next = title.index(after: index)
            let charBytes = title.utf8.distance(from: index, to: next)
            let nextChars = charCount + 1
            let nextBytes = byteCount + charBytes
            if nextChars > 80 || nextBytes > 320 {
                var result = String()
                result.reserveCapacity(title.utf8.distance(from: title.startIndex, to: cutIndex) + 3)
                result.append(contentsOf: title[..<cutIndex])
                result.append("…")
                return result
            }
            charCount = nextChars
            byteCount = nextBytes
            index = next
            if charCount <= 79 && byteCount <= 317 {
                cutIndex = index
            }
        }
        return title
    }
}

struct SessionCommandMetadata: Codable, Sendable, Equatable {
    var sessionID: SessionID
    var expectedRevision: SessionRevision?
    var operationID: OperationID
    var takeover: Bool = false
}

struct SessionResponseWire: Codable, Sendable, Equatable {
    enum Outcome: Codable, Sendable, Equatable {
        case applied
        case duplicate
        case rejected(SessionRejectionReason)
    }

    var sessionID: SessionID
    var revision: SessionRevision
    var activeControllerID: ControllerID?
    var acknowledgedOperationID: OperationID?
    var updatedAt: Date
    var outcome: Outcome

    init(from response: SessionResponse) {
        self.sessionID = response.snapshot.sessionID
        self.revision = response.snapshot.revision
        self.activeControllerID = response.snapshot.activeControllerID
        self.acknowledgedOperationID = response.acknowledgedOperationID
        self.updatedAt = response.snapshot.updatedAt
        switch response.outcome {
        case .applied: self.outcome = .applied
        case .duplicate: self.outcome = .duplicate
        case .rejected(let reason): self.outcome = .rejected(reason)
        }
    }

    func toSessionResponse(queue: PlaybackQueue, positionSeconds: Double) -> SessionResponse {
        let mappedOutcome: SessionResponseOutcome
        switch outcome {
        case .applied: mappedOutcome = .applied
        case .duplicate: mappedOutcome = .duplicate
        case .rejected(let reason): mappedOutcome = .rejected(reason)
        }
        let snapshot = SessionSnapshot(
            sessionID: sessionID,
            revision: revision,
            activeControllerID: activeControllerID,
            queue: queue,
            positionSeconds: positionSeconds,
            updatedAt: updatedAt
        )
        return SessionResponse(snapshot: snapshot, acknowledgedOperationID: acknowledgedOperationID, outcome: mappedOutcome)
    }
}

/// Length-prefixed JSON is confined to an authenticated TLS channel. Never log packet contents.
struct ReceiverPacket: Codable, Sendable {
    var hello: PairingHello? = nil
    var approval: PairingResponse? = nil
    var command: ReceiverCommand? = nil
    var status: ReceiverStatus? = nil
    var sessionCommand: SessionCommandMetadata? = nil
    var sessionResponse: SessionResponseWire? = nil
}

enum ReceiverWire {
    static let approvalService = "_openscreen2._tcp"
    static let service = "_openscreen._tcp"
    static let maximum = ReceiverWireLimit.maximum
    private static let encoderLock = NSLock()
    private static let encoder = JSONEncoder()
    private static let decoderLock = NSLock()
    private static let decoder = JSONDecoder()

    static func encode(_ packet: ReceiverPacket) throws -> Data {
        var packet = packet
        var body = try encoderLock.withLock { try encoder.encode(packet) }
        // A status that does not fit would close the connection, so send less of it instead.
        while body.count > maximum, packet.status?.shrink() == true {
            body = try encoderLock.withLock { try encoder.encode(packet) }
        }
        guard body.count <= maximum else { throw CocoaError(.coderInvalidValue) }
        var length = UInt32(body.count).bigEndian
        var frame = Data(capacity: 4 + body.count)
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(body)
        return frame
    }

    static func decodePacket(_ data: Data) -> ReceiverPacket? {
        decoderLock.withLock { try? decoder.decode(ReceiverPacket.self, from: data) }
    }
    static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let b0 = header.startIndex
        let b1 = header.index(after: b0)
        let b2 = header.index(after: b1)
        let b3 = header.index(after: b2)
        let size = (Int(header[b0]) << 24) | (Int(header[b1]) << 16) | (Int(header[b2]) << 8) | Int(header[b3])
        return (1...maximum).contains(size) ? size : nil
    }
}
