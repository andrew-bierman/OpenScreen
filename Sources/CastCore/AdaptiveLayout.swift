import Foundation

/// Width thresholds for layouts that must work on compact phones, foldables and Duo-style split
/// screens, and large iPad windows. Size classes alone miss narrow regular-width windows, such as a
/// small Stage Manager window, so decisions here also look at the real width in points.
public enum AdaptiveLayout {
    /// Below this width a video and a 320-point side column do not both fit.
    public static let minimumSideBySideWidth: Double = 640
    public static let minimumSideColumnWidth: Double = 320
    public static let maximumSideColumnWidth: Double = 420
    /// Share of the container given to the side column before clamping.
    public static let sideColumnFraction: Double = 0.33

    /// Whether primary content and a side column should sit next to each other.
    public static func usesSideBySide(containerWidth: Double, isRegularWidth: Bool) -> Bool {
        isRegularWidth && containerWidth >= minimumSideBySideWidth
    }

    /// Width of the side column, kept readable on small windows and bounded on very wide ones.
    public static func sideColumnWidth(containerWidth: Double) -> Double {
        let proposed = containerWidth * sideColumnFraction
        return min(max(proposed, minimumSideColumnWidth), maximumSideColumnWidth)
    }
}

extension AdaptiveLayout {
    /// Width of the companion panel column shown beside the browser.
    public static let sidePanelWidth: Double = 360
    /// Narrowest content the browser stays usable at beside the panel column.
    public static let minimumContentWidthBesidePanel: Double = 360

    /// Whether a companion panel should sit beside the content. A narrow regular-width window, such as
    /// a small Stage Manager window or a split screen, has no room for a 360-point column next to the
    /// page, so the panel opens as a sheet there. A width not yet measured follows the size class.
    public static func usesSidePanel(containerWidth: Double?, isRegularWidth: Bool) -> Bool {
        guard isRegularWidth else { return false }
        guard let containerWidth, containerWidth > 0 else { return true }
        return containerWidth >= sidePanelWidth + minimumContentWidthBesidePanel
    }
}
