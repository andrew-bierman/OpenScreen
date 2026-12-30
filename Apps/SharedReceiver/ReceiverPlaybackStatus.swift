import AVFoundation

@MainActor
enum ReceiverPlaybackStatus {
    static func observe(_ player: AVPlayer) -> ReceiverStatus {
        guard let item = player.currentItem else { return ReceiverStatus(phase: ReceiverPhase.idle.rawValue) }
        if item.status == .failed {
            return ReceiverStatus(
                phase: ReceiverPhase.failed.rawValue,
                message: "The TV could not open this source. Refresh the source on your phone or retry."
            )
        }
        guard item.status == .readyToPlay else {
            return ReceiverStatus(phase: ReceiverPhase.loading.rawValue)
        }
        let rawPosition = player.currentTime().seconds
        let rawDuration = item.duration.seconds
        let hasFiniteDuration = rawDuration.isFinite && rawDuration > 0
        let phase: String
        switch player.timeControlStatus {
        case .playing:
            phase = ReceiverPhase.playing.rawValue
        case .waitingToPlayAtSpecifiedRate:
            phase = ReceiverPhase.buffering.rawValue
        default:
            if rawDuration.isFinite, rawPosition.isFinite, rawPosition >= rawDuration {
                phase = ReceiverPhase.ended.rawValue
            } else {
                phase = ReceiverPhase.paused.rawValue
            }
        }
        return ReceiverStatus(
            phase: phase,
            position: rawPosition.isFinite ? rawPosition : 0,
            duration: hasFiniteDuration ? rawDuration : nil
        )
    }
}
