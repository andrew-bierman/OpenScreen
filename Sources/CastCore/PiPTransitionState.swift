import Foundation

/// Lifecycle phase for iOS Picture-in-Picture transitions.
public enum PiPPhase: String, Equatable, Sendable {
    case inactive
    case starting
    case active
    case restoring
    case handingOffToReceiver
}

/// External events driving `PiPTransitionState`.
public enum PiPEvent: Equatable, Sendable {
    case requestStart(isPrivate: Bool, isCastingToReceiver: Bool, wasPlaying: Bool)
    case didStart
    case startFailed
    case requestRestoreToForeground
    case didRestoreToForeground
    case beginReceiverHandoff
    case completeReceiverHandoff
    case enterPrivateCover
    case stop
}

/// Side effects emitted by `PiPTransitionState` for the UI / AVPlayer host to execute.
public enum PiPEffect: Equatable, Sendable {
    case startSystemPiP
    case stopSystemPiP
    case pauseLocalAudio
    case resumeLocalPlayback
    case restoreForegroundUI
}

/// Pure deterministic state machine governing iOS Picture-in-Picture, TV cast handoff, and private-cover dismissal.
///
/// Guard rails:
/// - Refuses to enter PiP for private items or while actively casting to a receiver.
/// - Immediately emits `.pauseLocalAudio` and `.stopSystemPiP` upon TV handoff to prevent double audio.
/// - Auto-dismisses PiP and clears resume state when entering private-cover background mode.
/// - Preserves local playback resume intent across foreground restoration.
public struct PiPTransitionState: Equatable, Sendable {
    public private(set) var phase: PiPPhase
    public private(set) var shouldResumeOnRestore: Bool
    public private(set) var isLocalAudioPausedForHandoff: Bool

    public var isPiPVisible: Bool {
        phase == .starting || phase == .active || phase == .restoring
    }

    public init(
        phase: PiPPhase = .inactive,
        shouldResumeOnRestore: Bool = false,
        isLocalAudioPausedForHandoff: Bool = false
    ) {
        self.phase = phase
        self.shouldResumeOnRestore = shouldResumeOnRestore
        self.isLocalAudioPausedForHandoff = isLocalAudioPausedForHandoff
    }

    @discardableResult
    public mutating func transition(_ event: PiPEvent) -> [PiPEffect] {
        switch event {
        case let .requestStart(isPrivate, isCastingToReceiver, wasPlaying):
            guard phase == .inactive, !isPrivate, !isCastingToReceiver else {
                return []
            }
            phase = .starting
            shouldResumeOnRestore = wasPlaying
            isLocalAudioPausedForHandoff = false
            return [.startSystemPiP]

        case .didStart:
            guard phase == .starting else { return [] }
            phase = .active
            return []

        case .startFailed:
            guard phase == .starting else { return [] }
            phase = .inactive
            shouldResumeOnRestore = false
            return []

        case .requestRestoreToForeground:
            guard phase == .active || phase == .starting else { return [] }
            phase = .restoring
            return [.restoreForegroundUI]

        case .didRestoreToForeground:
            guard phase == .restoring || phase == .active else { return [] }
            let shouldResume = shouldResumeOnRestore && !isLocalAudioPausedForHandoff
            phase = .inactive
            shouldResumeOnRestore = false
            return shouldResume ? [.resumeLocalPlayback] : []

        case .beginReceiverHandoff:
            isLocalAudioPausedForHandoff = true
            shouldResumeOnRestore = false
            switch phase {
            case .starting, .active, .restoring:
                phase = .handingOffToReceiver
                return [.pauseLocalAudio, .stopSystemPiP]
            case .inactive:
                phase = .handingOffToReceiver
                return [.pauseLocalAudio]
            case .handingOffToReceiver:
                return []
            }

        case .completeReceiverHandoff:
            guard phase == .handingOffToReceiver else { return [] }
            phase = .inactive
            return []

        case .enterPrivateCover:
            shouldResumeOnRestore = false
            switch phase {
            case .starting, .active, .restoring:
                phase = .inactive
                return [.pauseLocalAudio, .stopSystemPiP]
            case .handingOffToReceiver:
                phase = .inactive
                return []
            case .inactive:
                return []
            }

        case .stop:
            let wasVisible = isPiPVisible
            phase = .inactive
            shouldResumeOnRestore = false
            isLocalAudioPausedForHandoff = false
            return wasVisible ? [.stopSystemPiP] : []
        }
    }
}
