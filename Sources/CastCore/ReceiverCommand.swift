import Foundation
public enum ReceiverCommand: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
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
    public var description: String {
        switch self {
        case .load(let url, _): "load(\(SafeURL.display(url)))"
        case .enqueue(let url, _): "enqueue(\(SafeURL.display(url)))"
        case .addView(let url, _): "addView(\(SafeURL.display(url)))"
        case .removeView(let id): "removeView(\(id))"
        case .focusAudio(let id): "focusAudio(\(id))"
        case .expandView(let id): "expandView(\(id))"
        case .retryView(let id): "retryView(\(id))"
        case .restoreGrid: "restoreGrid"
        case .exitMultiview: "exitMultiview"
        case .next: "next"
        case .retryCurrent: "retryCurrent"
        case .removeCurrent: "removeCurrent"
        case .play: "play"
        case .pause: "pause"
        case .seek(let value): "seek(\(value))"
        case .stop: "stop"
        case .status: "status"
        }
    }
    public var debugDescription: String { description }
}
