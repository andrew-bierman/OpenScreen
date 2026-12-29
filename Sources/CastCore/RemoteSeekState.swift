import Foundation

/// The position a remote shows while the receiver catches up with it. Status arrives about once a second,
/// so without this a slider would jump back between the drag and the next status.
public struct RemoteSeekState: Equatable, Sendable {
    /// A status this close to the target means the receiver has arrived.
    public static let tolerance = 2.0
    /// After this long the receiver's own position wins, even far from the target.
    public static let timeout: TimeInterval = 3

    private enum Hold: Equatable, Sendable {
        case none
        case dragging(Double)
        case waiting(Double, until: Date)
    }

    private var position = 0.0
    private var hold = Hold.none

    public init() {}

    public var displayedPosition: Double {
        switch hold {
        case .none: position
        case .dragging(let target), .waiting(let target, _): target
        }
    }

    public var isDragging: Bool {
        if case .dragging = hold { return true }
        return false
    }

    public var isWaitingForReceiver: Bool {
        if case .waiting = hold { return true }
        return false
    }

    public var isSeeking: Bool { isDragging || isWaitingForReceiver }

    public mutating func receive(position: Double, at now: Date) {
        let safe = position.isFinite && position > 0 ? position : 0
        self.position = safe
        if case .waiting(let target, let deadline) = hold, abs(safe - target) <= Self.tolerance || now >= deadline {
            hold = .none
        }
    }

    public mutating func drag(to target: Double) {
        let safe = target.isFinite && target > 0 ? target : 0
        hold = .dragging(safe)
    }

    /// Discards an active drag without emitting a seek (for example when the current item changes).
    public mutating func cancelDrag() {
        if case .dragging = hold { hold = .none }
    }

    /// Ends a drag. Returns the position to send, or nil when there was no drag.
    public mutating func release(at now: Date) -> Double? {
        guard case .dragging(let target) = hold else { return nil }
        hold = .waiting(target, until: now.addingTimeInterval(Self.timeout))
        return target
    }

    /// Moves from the displayed position, so quick repeated skips add up. Returns the position to send.
    public mutating func skip(by seconds: Double, duration: Double, at now: Date) -> Double {
        let safeDelta = seconds.isFinite ? seconds : 0
        let upper = duration.isFinite ? max(duration, 0) : 0
        let target = min(max(displayedPosition + safeDelta, 0), upper)
        hold = .waiting(target, until: now.addingTimeInterval(Self.timeout))
        return target
    }

    /// Formats a playback timestamp as `M:SS` (or `H:MM:SS` at or above one hour) without allocating a `FormatStyle`.
    public static func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let clamped = min(seconds.rounded(.down), Double(Int.max / 2))
        let total = Int(clamped)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let secText = secs < 10 ? "0\(secs)" : "\(secs)"
        if hours > 0 {
            let minText = minutes < 10 ? "0\(minutes)" : "\(minutes)"
            return "\(hours):\(minText):\(secText)"
        }
        return "\(minutes):\(secText)"
    }

    /// Formats remaining playback duration as `-M:SS` (or `-H:MM:SS`), clamped to zero.
    public static func formatRemaining(position: Double, duration: Double) -> String {
        guard duration.isFinite, duration > 0 else { return "-0:00" }
        let safePosition = position.isFinite && position > 0 ? position : 0
        let remaining = max(0, duration.rounded(.down) - safePosition.rounded(.down))
        return "-\(formatClock(remaining))"
    }
}

/// Coalesces consecutive queued `.seek` commands so rapid scrubbing or repeated skip taps
/// transmit only the latest target position instead of backlogging round-trips over the wire.
public enum SeekCommandCoalescer {
    /// Appends `incoming` to `queue`, replacing a trailing `.seek` when `incoming` is also `.seek`
    /// and `canCoalesce(existing, incoming)` returns true. Returns true if coalesced.
    @discardableResult
    public static func append<Element>(
        _ incoming: Element,
        to queue: inout [Element],
        command: (Element) -> ReceiverCommand,
        canCoalesce: (Element, Element) -> Bool = { _, _ in true }
    ) -> Bool {
        if case .seek = command(incoming),
           let last = queue.last,
           case .seek = command(last),
           canCoalesce(last, incoming) {
            queue[queue.count - 1] = incoming
            return true
        }
        queue.append(incoming)
        return false
    }
}
