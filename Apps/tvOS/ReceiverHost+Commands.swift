import AVFoundation
import Foundation
import CastCore

extension ReceiverHost {
    /// Commands from the legacy pairing path and tests. Production remote commands arrive via
    /// `executeSessionCommand` with an authenticated controller, so this must never act as the owner there.
    func execute(_ command: ReceiverCommand) {
        guard legacyPairingForTests else { return }
        executeLocal(command)
    }

    /// Commands that originate on the TV itself: auto-advance at the end of an item and the on-screen
    /// Multiview exit. They run with the current owner's authority, or without claiming ownership.
    func executeLocal(_ command: ReceiverCommand) {
        if let owner = sessionAuthority.activeControllerID {
            _ = executeSessionCommand(command, controllerID: owner, metadata: nil)
        } else {
            // The legacy pairing path has no TLS peer. Apply the command without
            // installing a synthetic controller that would block a real phone.
            _ = executeSessionCommand(
                command,
                controllerID: ControllerID("local-receiver"),
                metadata: nil,
                claimController: false
            )
        }
    }

    /// True while the single player shows a bundled sample, which has its own on-screen controls because
    /// no phone may be connected.
    var isPlayingDemo: Bool {
        let items = sessionAuthority.queue.items
        let index = sessionAuthority.playbackIndex
        return hasMedia && !multiview.isActive && items.indices.contains(index) && DemoMedia.clip(for: items[index].url) != nil
    }

    func playDemo() {
        let clip = DemoMedia.Clip.aurora
        executeLocal(.load(clip.url, title: clip.title))
    }

    func playMultiviewDemo() {
        for clip in DemoMedia.Clip.allCases { executeLocal(.addView(clip.url, title: clip.title)) }
    }

    @discardableResult
    func executeSessionCommand(
        _ command: ReceiverCommand,
        controllerID: ControllerID,
        metadata: SessionCommandMetadata?,
        claimController: Bool = true
    ) -> SessionResponse? {
        guard command.isValid else {
            return SessionResponse(
                snapshot: sessionAuthority.snapshot(),
                acknowledgedOperationID: metadata?.operationID,
                outcome: .rejected(.invalidCommand)
            )
        }
        let targetSession = metadata?.sessionID ?? sessionAuthority.sessionID
        let operationID = metadata?.operationID ?? OperationID()
        let isTakeover = metadata?.takeover == true
        if isTakeover {
            let previousOwner = sessionAuthority.activeControllerID
            let takeoverResponse = sessionAuthority.takeover(
                by: controllerID,
                sessionID: targetSession,
                operationID: OperationID("takeover:\(operationID.rawValue)")
            )
            if case .applied = takeoverResponse.outcome {
                if PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: previousOwner, newOwner: controllerID) {
                    removePrivateItemsAndStopIfNeeded()
                }
            } else {
                return takeoverResponse
            }
        }
        let itemBefore = sessionAuthority.currentItemID
        let envelope = SessionCommandEnvelope(
            sessionID: targetSession,
            expectedRevision: isTakeover ? nil : metadata?.expectedRevision,
            operationID: operationID,
            controllerID: controllerID,
            command: command
        )
        if multiview.isActive {
            switch command {
            case .next, .retryCurrent, .removeCurrent, .seek, .playItem, .removeItem, .selectSubtitle:
                // Queue navigation waits for Multiview to exit. Ownership and revision are still
                // enforced, and the controller gets an explicit acknowledgement or rejection.
                return sessionAuthority.acknowledgeWithoutApplying(envelope)
            default: break
            }
        }
        let response = sessionAuthority.apply(envelope, claimController: claimController)
        guard case .applied = response.outcome else {
            return response
        }
        switch command {
        case .load:
            multiview.exit(preservingQueuePlayer: false)
            player.isMuted = false
            loadCurrent()
        case .enqueue:
            if player.currentItem == nil && !multiview.isActive, !sessionAuthority.queue.items.isEmpty {
                sessionAuthority.selectPlaybackIndex(sessionAuthority.queue.items.count - 1)
                loadCurrent()
            } else { continueIfCurrentEnded() }
        case .addView(let url, let title, let isPrivate):
            let primary: MultiviewTile?
            let playingIndex = sessionAuthority.playbackIndex
            if let id = sessionAuthority.currentItemID, player.currentItem != nil {
                let entry = sessionAuthority.queue.items[playingIndex]
                primary = MultiviewTile(id: id, url: entry.url, title: entry.title, player: player, usesQueuePlayer: true, isPrivate: entry.isPrivate)
            } else { primary = nil }
            multiview.add(url: url, title: title, isPrivate: isPrivate, primary: primary)
        case .removeView(let id):
            multiview.remove(id)
            if !multiview.isActive && queueLoadDeferred { loadCurrent() }
        case .focusAudio(let id): multiview.focusAudio(id)
        case .expandView(let id): multiview.expand(id)
        case .restoreGrid: multiview.restoreGrid()
        case .retryView(let id): multiview.retry(id)
        case .exitMultiview: if multiview.isActive { exitMultiview() } // A repeated exit must not forget a pause.
        case .next, .playItem, .removeItem:
            // Removing an earlier item moves the index, but the same video keeps playing.
            if sessionAuthority.currentItemID != itemBefore { loadCurrent() }
        case .selectSubtitle(let index, let itemID):
            guard itemID == sessionAuthority.currentItemID, let candidate = currentCandidate else { break }
            loadSubtitles(at: index, of: candidate)
        case .retryCurrent: loadCurrent()
        case .removeCurrent:
            loadCurrent()
        case .play: if multiview.isActive { multiview.play() } else { player.play() }
        case .pause:
            resumeTask?.cancel()
            if multiview.isActive { multiview.pause() } else { player.pause() }
        case .stop:
            queueLoadDeferred = false
            recovery.cancel()
            multiview.exit(preservingQueuePlayer: false)
            clearSubtitles()
            player.isMuted = false
            player.pause()
            player.replaceCurrentItem(with: nil)
        case .seek(let position):
            guard let duration = player.currentItem?.duration.seconds, duration.isFinite, position <= duration else { break }
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            showSubtitle(at: position)
        case .status: break
        }
        setHasMedia(player.currentItem != nil)
        // An addition can also start the next video. Report that revision, so the phone's next command is not stale.
        guard sessionAuthority.revision != response.snapshot.revision else { return response }
        return SessionResponse(
            snapshot: sessionAuthority.snapshot(),
            acknowledgedOperationID: response.acknowledgedOperationID,
            outcome: response.outcome
        )
    }
}
