import Foundation
import CastCore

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
    static let maximum = 16_384
    static func encode(_ packet: ReceiverPacket) throws -> Data {
        let body = try JSONEncoder().encode(packet)
        guard body.count <= maximum else { throw CocoaError(.coderInvalidValue) }
        var length = UInt32(body.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + body
    }
    /// Room reserved for session metadata that wraps a command.
    static let envelopeReserve = 1_024
    static func fitsCommand(_ command: ReceiverCommand) -> Bool {
        guard let body = try? JSONEncoder().encode(ReceiverPacket(command: command)) else { return false }
        return body.count + envelopeReserve <= maximum
    }
    static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        return (1...maximum).contains(size) ? size : nil
    }
}
