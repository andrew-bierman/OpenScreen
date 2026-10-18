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

/// Length-prefixed JSON is confined to an authenticated TLS channel. Never log packet contents.
struct ReceiverPacket: Codable, Sendable {
    var hello: PairingHello? = nil
    var approval: PairingResponse? = nil
    var command: ReceiverCommand? = nil
    var status: ReceiverStatus? = nil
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
    static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        return (1...maximum).contains(size) ? size : nil
    }
}
