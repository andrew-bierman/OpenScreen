import Foundation

/// Wire-size rules shared by the sender, the receiver framing and tests.
/// The framing encoder is a default `JSONEncoder` (slashes escaped), the same one used here,
/// so sizes measured here match what `ReceiverWire.encode` produces.
public enum ReceiverWireLimit {
    public static let maximum = 16_384
    /// Room kept for the packet wrapper and session metadata around a command.
    public static let envelopeReserve = 1_024
    private static let encoderLock = NSLock()
    private static let encoder = JSONEncoder()

    public static func encodedSize(of command: ReceiverCommand) -> Int? {
        encoderLock.withLock { try? encoder.encode(command) }?.count
    }

    /// True when the command is valid and, with the envelope reserve, fits one frame.
    public static func fits(_ command: ReceiverCommand) -> Bool {
        guard command.isValid else { return false }
        if isGuaranteedWithinLimit(command) { return true }
        guard let size = encodedSize(of: command) else { return false }
        return size + envelopeReserve <= maximum
    }

    /// Provable worst-case JSON size bound (6 bytes per UTF-8 byte for `\u00XX` escaping) that lets
    /// typical commands bypass `encoderLock` and `JSONEncoder` allocation without ever misclassifying
    /// payloads near the frame ceiling.
    private static func isGuaranteedWithinLimit(_ command: ReceiverCommand) -> Bool {
        let available = maximum - envelopeReserve
        switch command {
        case .play, .pause, .stop, .status, .next, .retryCurrent, .removeCurrent,
             .restoreGrid, .exitMultiview, .seek,
             .removeView, .focusAudio, .expandView, .retryView, .playItem, .removeItem,
             .selectSubtitle:
            return true
        case .addView(let url, let title, _):
            guard url.baseURL == nil else { return false }
            let fixed = 96
            guard available > fixed else { return false }
            let raw = url.absoluteString.utf8.count + title.utf8.count
            return raw <= (available - fixed) / 6
        case .load(let url, let title, _, let subtitles),
             .enqueue(let url, let title, _, let subtitles):
            guard url.baseURL == nil else { return false }
            let fixed = 128 + subtitles.count * 64
            guard available > fixed else { return false }
            let maxRaw = (available - fixed) / 6
            var raw = url.absoluteString.utf8.count + title.utf8.count
            if raw > maxRaw { return false }
            for subtitle in subtitles {
                guard subtitle.url.baseURL == nil else { return false }
                raw += subtitle.url.absoluteString.utf8.count
                    + subtitle.language.utf8.count
                    + subtitle.label.utf8.count
                    + (subtitle.format?.utf8.count ?? 0)
                if raw > maxRaw { return false }
            }
            return true
        }
    }
}
