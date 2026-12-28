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
}
