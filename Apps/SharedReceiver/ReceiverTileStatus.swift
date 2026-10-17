import Foundation

struct ReceiverTileStatus: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let phase: String
    let message: String?
    let hasAudio: Bool
}
