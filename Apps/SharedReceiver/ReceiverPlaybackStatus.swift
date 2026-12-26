import AVFoundation

@MainActor
enum ReceiverPlaybackStatus {
    static func observe(_ player: AVPlayer) -> ReceiverStatus {
        guard let item = player.currentItem else { return ReceiverStatus(phase: ReceiverPhase.idle.rawValue) }
        if item.status == .failed { return ReceiverStatus(phase: ReceiverPhase.failed.rawValue, message: "The TV could not open this source. Refresh the source on your phone or retry.") }
        let phase: String
        if item.status != .readyToPlay { phase = ReceiverPhase.loading.rawValue }
        else if player.timeControlStatus == .playing { phase = ReceiverPhase.playing.rawValue }
        else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate { phase = ReceiverPhase.buffering.rawValue }
        else if item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds { phase = ReceiverPhase.ended.rawValue }
        else { phase = ReceiverPhase.paused.rawValue }
        let position = player.currentTime().seconds
        let duration = item.duration.seconds
        return ReceiverStatus(phase: phase, position: position.isFinite ? position : 0, duration: duration.isFinite && duration > 0 ? duration : nil)
    }
}
