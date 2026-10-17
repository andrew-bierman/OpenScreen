public struct ReceiverCapabilities: Sendable {
    public let formats: Set<MediaKind>
    public let browserCredentials: Bool
    public let directPlayback: Bool
    public func supports(_ kind: MediaKind) -> Bool { formats.contains(kind) }
    public static let appleTV = ReceiverCapabilities(formats: [.hls, .progressive], browserCredentials: false, directPlayback: true)
}
