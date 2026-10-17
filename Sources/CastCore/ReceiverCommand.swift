import Foundation
public enum ReceiverCommand: Codable, Equatable, Sendable {
    case load(URL, title: String)
    case enqueue(URL, title: String)
    case addView(URL, title: String)
    case removeView(UUID)
    case focusAudio(UUID)
    case expandView(UUID)
    case retryView(UUID)
    case restoreGrid
    case exitMultiview
    case next
    case retryCurrent
    case removeCurrent
    case play
    case pause
    case seek(Double)
    case stop
    case status
    public var isValid: Bool {
        switch self {
        case .load(let url, let title), .enqueue(let url, let title), .addView(let url, let title): SafeURL.isNetworkMedia(url) && title.utf8.count <= 2048
        case .seek(let value): value.isFinite && value >= 0 && value <= 31_536_000
        default: true
        }
    }
}
