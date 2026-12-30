import Foundation
import CastCore

/// Choices the viewer makes on the TV itself. They run as session commands, so a connected phone sees the
/// new revision, subtitle choice and current video.
extension ReceiverHost {
    /// Names of the current video's tracks, in the order that `selectSubtitle` counts them.
    var subtitleChoices: [String] {
        currentCandidate?.subtitles.map { "\($0.label) (\($0.language))" } ?? []
    }

    var canPlayPrevious: Bool {
        sessionAuthority.itemID(at: sessionAuthority.playbackIndex - 1) != nil
    }

    var canPlayNext: Bool {
        sessionAuthority.itemID(at: sessionAuthority.playbackIndex + 1) != nil
    }

    /// `itemID` is the video whose choices were on screen. The queue may have moved on since then.
    func chooseSubtitleOnTV(_ index: Int?, itemID: UUID) {
        executeLocal(.selectSubtitle(index, itemID: itemID))
    }

    func playPreviousOnTV() {
        guard let previous = sessionAuthority.itemID(at: sessionAuthority.playbackIndex - 1) else { return }
        executeLocal(.playItem(previous))
    }

    func playNextOnTV() {
        guard canPlayNext else { return }
        executeLocal(.next)
    }
}
