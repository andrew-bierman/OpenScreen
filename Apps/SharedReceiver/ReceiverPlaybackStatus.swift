import AVFoundation

@MainActor
enum ReceiverPlaybackStatus {
    static func observe(_ player: AVPlayer) -> ReceiverStatus {
        guard let item = player.currentItem else { return ReceiverStatus(phase: "Idle") }
        if item.status == .failed { return ReceiverStatus(phase: "Failed", message: "The TV could not open this source. Refresh the source on your phone or retry.") }
        let phase: String
        if item.status != .readyToPlay { phase = "Loading" }
        else if player.timeControlStatus == .playing { phase = "Playing" }
        else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate { phase = "Buffering" }
        else if item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds { phase = "Ended" }
        else { phase = "Paused" }
        let position = player.currentTime().seconds
        let duration = item.duration.seconds
        return ReceiverStatus(phase: phase, position: position.isFinite ? position : 0, duration: duration.isFinite && duration > 0 ? duration : nil)
    }
}
