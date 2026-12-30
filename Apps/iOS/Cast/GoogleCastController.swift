import CastCore
import GoogleCastDynamic
import Observation

@MainActor
@Observable
final class GoogleCastController: NSObject {
    static let shared = GoogleCastController()
    private(set) var connected = false
    private(set) var deviceName: String?
    private(set) var currentTitle: String?
    private(set) var message: String?
    private(set) var phase: PlaybackPhase = .disconnected
    private(set) var queueCount = 0
    private(set) var streamPosition: TimeInterval = 0
    private(set) var streamDuration: TimeInterval = 0
    static let skipAccumulationWindow: TimeInterval = 2.5
    @ObservationIgnored private var started = false
    @ObservationIgnored private var client: GCKRemoteMediaClient?
    @ObservationIgnored private var requests: [ObjectIdentifier: GCKRequest] = [:]
    @ObservationIgnored private var pendingSkipTarget: TimeInterval?
    @ObservationIgnored private var pendingSkipDeadline: Date?

    func start() {
        guard !started else { return }
        GoogleCastRuntime.configure()
        started = true
        GCKCastContext.sharedInstance().sessionManager.add(self)
        refreshSession()
    }

    func load(_ candidate: MediaCandidate) {
        guard let media = validated(candidate), let client = readyClient() else { return }
        clearPendingSkip()
        let builder = GCKMediaLoadRequestDataBuilder()
        builder.mediaInformation = media
        builder.autoplay = true
        track(client.loadMedia(with: builder.build()))
    }

    func enqueue(_ candidate: MediaCandidate) {
        guard let media = validated(candidate), let client = readyClient() else { return }
        guard client.mediaStatus?.queueHasCurrentItem == true else {
            setMessage("Play a video before adding to the Cast queue.")
            return
        }
        let builder = GCKMediaQueueItemBuilder()
        builder.mediaInformation = media
        builder.autoplay = true
        track(client.queueInsert(builder.build(), beforeItemWithID: kGCKMediaQueueInvalidItemID))
    }

    func play() { command { $0.play() } }
    func pause() { command { $0.pause() } }
    func togglePlayPause() {
        if phase == .playing { pause() } else { play() }
    }
    func stop() {
        clearPendingSkip()
        command { $0.stop() }
    }
    func previous() {
        clearPendingSkip()
        command { $0.queuePreviousItem() }
    }
    func next() {
        clearPendingSkip()
        command { $0.queueNextItem() }
    }
    /// The SDK reports status only when playback changes, so a visible scrubber asks for the position.
    func refreshPosition() {
        guard connected, let client else { return }
        let raw = client.approximateStreamPosition()
        let position = (raw.isFinite && raw >= 0) ? raw : 0
        if let target = pendingSkipTarget, let deadline = pendingSkipDeadline {
            if abs(position - target) <= RemoteSeekState.tolerance || Date() >= deadline {
                clearPendingSkip()
            } else {
                setStreamPosition(target)
                return
            }
        }
        setStreamPosition(position)
    }
    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, let client = readyClient() else { return }
        clearPendingSkip()
        let rawDuration = client.mediaStatus?.mediaInformation?.streamDuration
        let duration: Double? = if let rawDuration, rawDuration.isFinite, rawDuration > 0 { rawDuration } else { nil }
        sendSeek(to: SeekBounds.clamped(seconds, duration: duration), client: client)
    }
    func skip(by delta: TimeInterval) {
        guard delta.isFinite, let client = readyClient() else { return }
        let now = Date()
        let rawDuration = client.mediaStatus?.mediaInformation?.streamDuration
        guard let target = Self.nextSkipTarget(
            currentPosition: client.approximateStreamPosition(),
            pendingTarget: pendingSkipTarget,
            pendingDeadline: pendingSkipDeadline,
            delta: delta,
            duration: rawDuration,
            now: now
        ) else { return }
        pendingSkipTarget = target
        pendingSkipDeadline = now.addingTimeInterval(Self.skipAccumulationWindow)
        sendSeek(to: target, client: client)
    }

    nonisolated static func nextSkipTarget(
        currentPosition: TimeInterval,
        pendingTarget: TimeInterval?,
        pendingDeadline: Date?,
        delta: TimeInterval,
        duration: TimeInterval?,
        now: Date = Date()
    ) -> TimeInterval? {
        guard delta.isFinite else { return nil }
        let base: TimeInterval
        if let pendingTarget, let pendingDeadline, now < pendingDeadline, pendingTarget.isFinite {
            base = pendingTarget
        } else {
            base = currentPosition.isFinite ? currentPosition : 0
        }
        let validDuration: Double? = if let duration, duration.isFinite, duration > 0 { duration } else { nil }
        return SeekBounds.clamped(base + delta, duration: validDuration)
    }

    private func sendSeek(to clamped: TimeInterval, client: GCKRemoteMediaClient) {
        setStreamPosition(clamped)
        let options = GCKMediaSeekOptions()
        options.interval = clamped
        track(client.seek(with: options))
    }

    private func clearPendingSkip() {
        pendingSkipTarget = nil
        pendingSkipDeadline = nil
    }

    private func setMessage(_ value: String?) {
        if message != value { message = value }
    }

    private func setStreamPosition(_ value: TimeInterval) {
        if streamPosition != value { streamPosition = value }
    }

    func disconnect() {
        guard started else { return }
        _ = GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(false)
        clearClient()
    }

    private func validated(_ candidate: MediaCandidate) -> GCKMediaInformation? {
        do { return try GoogleCastMedia.information(for: candidate) }
        catch GoogleCastMedia.ValidationError.privateSource {
            setMessage("Private browsing sources cannot be sent through Google Cast.")
        } catch {
            setMessage("This source format is not supported by this Cast integration.")
        }
        return nil
    }

    private func readyClient() -> GCKRemoteMediaClient? {
        guard connected, let client, client.connected else {
            setMessage("Connect to a Google Cast device first.")
            return nil
        }
        return client
    }

    private func command(_ action: (GCKRemoteMediaClient) -> GCKRequest) {
        guard let client = readyClient() else { return }
        track(action(client))
    }

    private func track(_ request: GCKRequest) {
        setMessage(nil)
        requests[ObjectIdentifier(request)] = request
        request.delegate = self
    }

    private func clearClient() {
        client?.remove(self)
        client = nil
        clearPendingSkip()
        for request in requests.values { request.delegate = nil }
        requests.removeAll()
        if connected { connected = false }
        if deviceName != nil { deviceName = nil }
        if currentTitle != nil { currentTitle = nil }
        if phase != .disconnected { phase = .disconnected }
        if queueCount != 0 { queueCount = 0 }
        setStreamPosition(0)
        if streamDuration != 0 { streamDuration = 0 }
    }

    private func refreshSession() {
        clearClient()
        let manager = GCKCastContext.sharedInstance().sessionManager
        guard manager.hasConnectedCastSession(),
              let session = manager.currentCastSession,
              let next = session.remoteMediaClient else { return }
        client = next
        if connected != next.connected { connected = next.connected }
        let nextDeviceName = session.device.friendlyName
        if deviceName != nextDeviceName { deviceName = nextDeviceName }
        next.add(self)
        update(next.mediaStatus)
        track(next.requestStatus())
    }

    private func update(_ status: GCKMediaStatus?) {
        guard let status else {
            clearPendingSkip()
            if phase != .idle { phase = .idle }
            if currentTitle != nil { currentTitle = nil }
            if queueCount != 0 { queueCount = 0 }
            setStreamPosition(0)
            if streamDuration != 0 { streamDuration = 0 }
            return
        }
        let nextQueueCount = Int(status.queueItemCount)
        if queueCount != nextQueueCount { queueCount = nextQueueCount }
        let nextTitle = status.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle)
        if currentTitle != nextTitle { currentTitle = nextTitle }
        let rawDuration = status.mediaInformation?.streamDuration ?? 0
        let nextDuration = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : 0
        if streamDuration != nextDuration { streamDuration = nextDuration }
        let rawPosition = client?.approximateStreamPosition() ?? status.streamPosition
        let nextPosition = (rawPosition.isFinite && rawPosition >= 0) ? rawPosition : 0
        if let target = pendingSkipTarget, let deadline = pendingSkipDeadline {
            if abs(nextPosition - target) <= RemoteSeekState.tolerance || Date() >= deadline {
                clearPendingSkip()
                setStreamPosition(nextPosition)
            } else {
                setStreamPosition(target)
            }
        } else {
            setStreamPosition(nextPosition)
        }
        let nextPhase: PlaybackPhase
        switch status.playerState {
        case .playing: nextPhase = .playing
        case .paused: nextPhase = .paused
        case .buffering, .loading: nextPhase = .loading
        case .idle:
            if status.idleReason == .error {
                nextPhase = .failed("The Cast receiver could not play this source.")
                setMessage("The Cast receiver could not play this source. Try another stream or quality.")
            } else { nextPhase = .idle }
        case .unknown: nextPhase = .idle
        @unknown default: nextPhase = .idle
        }
        if phase != nextPhase { phase = nextPhase }
    }
}

// Google Cast requires SDK calls and delivers these delegates on the main thread;
// its Objective-C protocols do not carry Swift concurrency annotations.
extension GoogleCastController: @preconcurrency GCKSessionManagerListener {
    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKCastSession) { refreshSession() }
    func sessionManager(_ sessionManager: GCKSessionManager, didResumeCastSession session: GCKCastSession) { refreshSession() }
    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKCastSession, withError error: Error?) {
        guard client === session.remoteMediaClient else { return }
        clearClient()
        if error != nil { message = "The Cast session ended. Reconnect to continue." }
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didSuspend session: GCKCastSession, with reason: GCKConnectionSuspendReason) {
        guard client === session.remoteMediaClient else { return }
        clearClient()
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKCastSession, withError error: Error) {
        if !connected { message = "Could not connect to the Cast device. Try again." }
    }
}

extension GoogleCastController: @preconcurrency GCKRemoteMediaClientListener {
    func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        guard self.client === client else { return }
        if connected != client.connected { connected = client.connected }
        update(mediaStatus)
    }
    func remoteMediaClientDidUpdateQueue(_ client: GCKRemoteMediaClient) {
        guard self.client === client else { return }
        update(client.mediaStatus)
    }
}

extension GoogleCastController: @preconcurrency GCKRequestDelegate {
    func requestDidComplete(_ request: GCKRequest) {
        guard requests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.delegate = nil
    }
    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        guard requests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.delegate = nil
        message = "The Cast request failed. Check the receiver and try again."
    }
    func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) {
        guard requests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.delegate = nil
        message = "The Cast request was interrupted. Try again."
    }
}
