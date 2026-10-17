import Foundation
public struct HLSVariant: Identifiable, Equatable, Sendable {
    public let url: URL
    public let height: Int?
    public let bandwidth: Int?
    public var id: String { url.absoluteString }
}
