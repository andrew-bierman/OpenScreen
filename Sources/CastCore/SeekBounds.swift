import Foundation

/// Bounds for a seek control driven by a duration that a receiver reports over the wire.
///
/// `Slider(in: 0...duration)` traps when the upper bound is below zero or not a number, and a
/// zero-length range leaves nothing to drag. A receiver that is older, buggy or still loading can
/// report any of those, so the control only appears for a usable duration.
public enum SeekBounds {
    /// The range a seek control may cover, or nil while the duration is missing or unusable.
    public static func range(duration: Double?) -> ClosedRange<Double>? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        return 0...duration
    }

    /// A position kept inside the item. Stale controls can hold a position from a longer item.
    public static func clamped(_ position: Double, duration: Double?) -> Double {
        guard position.isFinite, position > 0 else { return 0 }
        guard let range = range(duration: duration) else { return position }
        return min(position, range.upperBound)
    }
}
