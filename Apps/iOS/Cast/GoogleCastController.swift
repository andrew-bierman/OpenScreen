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
    @ObservationIgnored private var started = false
    @ObservationIgnored private var client: GCKRemoteMediaClient?
    @ObservationIgnored private var requests: [ObjectIdentifier: GCKRequest] = [:]

    func start() {
        guard !started else { return }
        GoogleCastRuntime.configure()
        started = true
        GCKCastContext.sharedInstance().sessionManager.add(self)
        refreshSession()
    }

    func load(_ candidate: MediaCandidate) {
        guard let media = validated(candidate), let client = readyClient() else { return }
        let builder = GCKMediaLoadRequestDataBuilder()
        builder.mediaInformation = media
        builder.autoplay = true
        track(client.loadMedia(with: builder.build()))
    }

    func enqueue(_ candidate: MediaCandidate) {
        guard let media = validated(candidate), let client = readyClient() else { return }
        guard client.mediaStatus?.queueHasCurrentItem == true else {
            message = "Play a video before adding to the Cast queue."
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
    func stop() { command { $0.stop() } }
    func previous() { command { $0.queuePreviousItem() } }
    func next() { command { $0.queueNextItem() } }
    /// The SDK reports status only when playback changes, so a visible scrubber asks for the position.
    func refreshPosition() {
        guard connected, let client else { return }
        let position = client.approximateStreamPosition()
        streamPosition = (position.isFinite && position >= 0) ? position : 0
    }
    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, let client = readyClient() else { return }
        seekClamped(to: seconds, client: client)
    }
    func skip(by delta: TimeInterval) {
        guard delta.isFinite, let client = readyClient() else { return }
        let current = client.approximateStreamPosition()
        let base = current.isFinite ? current : 0
        seekClamped(to: base + delta, client: client)
    }
    private func seekClamped(to seconds: TimeInterval, client: GCKRemoteMediaClient) {
        let rawDuration = client.mediaStatus?.mediaInformation?.streamDuration
        let duration: Double? = (rawDuration != nil && rawDuration!.isFinite && rawDuration! > 0) ? rawDuration : nil
        let clamped = SeekBounds.clamped(seconds, duration: duration)
        streamPosition = clamped
        let options = GCKMediaSeekOptions()
        options.interval = clamped
        track(client.seek(with: options))
    }
    func disconnect() {
        guard started else { return }
        _ = GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(false)
        clearClient()
    }

    private func validated(_ candidate: MediaCandidate) -> GCKMediaInformation? {
        do { return try GoogleCastMedia.information(for: candidate) }
        catch GoogleCastMedia.ValidationError.privateSource {
            message = "Private browsing sources cannot be sent through Google Cast."
        } catch {
            message = "This source format is not supported by this Cast integration."
        }
        return nil
    }

    private func readyClient() -> GCKRemoteMediaClient? {
        guard connected, let client, client.connected else {
            message = "Connect to a Google Cast device first."
            return nil
        }
        return client
    }

    private func command(_ action: (GCKRemoteMediaClient) -> GCKRequest) {
        guard let client = readyClient() else { return }
        track(action(client))
    }

    private func track(_ request: GCKRequest) {
        message = nil
        requests[ObjectIdentifier(request)] = request
        request.delegate = self
    }

    private func clearClient() {
        client?.remove(self)
        client = nil
        for request in requests.values { request.delegate = nil }
        requests.removeAll()
        connected = false
        deviceName = nil
        currentTitle = nil
        phase = .disconnected
        queueCount = 0
        streamPosition = 0
        streamDuration = 0
    }

    private func refreshSession() {
        clearClient()
        let manager = GCKCastContext.sharedInstance().sessionManager
        guard manager.hasConnectedCastSession(),
              let session = manager.currentCastSession,
              let next = session.remoteMediaClient else { return }
        client = next
        connected = next.connected
        deviceName = session.device.friendlyName
        next.add(self)
        update(next.mediaStatus)
        track(next.requestStatus())
    }

    private func update(_ status: GCKMediaStatus?) {
        guard let status else {
            phase = .idle
            currentTitle = nil
            queueCount = 0
            streamPosition = 0
            streamDuration = 0
            return
        }
        queueCount = Int(status.queueItemCount)
        currentTitle = status.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle)
        let duration = status.mediaInformation?.streamDuration ?? 0
        streamDuration = (duration.isFinite && duration > 0) ? duration : 0
        let position = client?.approximateStreamPosition() ?? status.streamPosition
        streamPosition = (position.isFinite && position >= 0) ? position : 0
        switch status.playerState {
        case .playing: phase = .playing
        case .paused: phase = .paused
        case .buffering, .loading: phase = .loading
        case .idle:
            if status.idleReason == .error {
                phase = .failed("The Cast receiver could not play this source.")
                message = "The Cast receiver could not play this source. Try another stream or quality."
            } else { phase = .idle }
        case .unknown: phase = .idle
        @unknown default: phase = .idle
        }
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
        connected = client.connected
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
