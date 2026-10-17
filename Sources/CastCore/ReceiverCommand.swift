import Foundation
public enum ReceiverCommand: Codable, Equatable, Sendable {
    case load(URL, title: String)
    case play
    case pause
    case seek(Double)
    case stop
    case status
    public var isValid: Bool {
        switch self {
        case .load(let url, let title): SafeURL.isNetworkMedia(url) && title.utf8.count <= 2048
        case .seek(let value): value.isFinite && value >= 0 && value <= 31_536_000
        default: true
        }
    }
}
