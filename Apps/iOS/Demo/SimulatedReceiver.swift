import AVFoundation
import CastCore
import Observation

/// An in-app stand-in for OpenScreen on Apple TV, for trying the TV flow with one device.
///
/// It follows the steps of the real receiver (find, approve, control) but opens no network connection
/// and stores no pairing. `NativeReceiverModel` handles real TVs.
@MainActor @Observable
final class SimulatedReceiver {
    enum Phase: Equatable { case searching, found, awaitingApproval, connected }

    static let name = "Simulated TV"
    let player = AVPlayer()
    private(set) var phase = Phase.searching
    private(set) var message = ""
    private(set) var currentTitle: String?
    @ObservationIgnored private let discoveryDelay: Duration
    @ObservationIgnored private var discovery: Task<Void, Never>?

    init(discoveryDelay: Duration = .seconds(1)) { self.discoveryDelay = discoveryDelay }

    var status: ReceiverStatus {
        var status = ReceiverPlaybackStatus.observe(player)
        status.currentTitle = currentTitle
        status.queueCount = currentTitle == nil ? 0 : 1
        return status
    }

    func search() {
        stop()
        message = "Searching for TVs…"
        let delay = discoveryDelay
        discovery = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.phase == .searching else { return }
            self.phase = .found
            self.message = "Choose your TV. Approve the first connection on its screen."
        }
    }

    func connect() {
        guard phase == .found else { return }
        phase = .awaitingApproval
        message = "Approve this phone on your TV."
    }

    func approve() {
        guard phase == .awaitingApproval else { return }
        phase = .connected
        message = "Connected to \(Self.name)"
    }

    func decline() {
        guard phase == .awaitingApproval else { return }
        phase = .found
        message = "Connection declined on the TV. Select it to request approval again."
    }

    func disconnect() {
        guard phase == .connected else { return }
        clearPlayer()
        phase = .found
        message = "Disconnected."
    }

    /// Applies the commands a single stream needs. Like the real receiver, it ignores them before approval.
    func send(_ command: ReceiverCommand) {
        guard phase == .connected, command.isValid else { return }
        switch command {
        case .load(let url, let title, _, _):
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: url)))
            currentTitle = title
            player.play()
        case .play:
            if status.phase == "Ended" { player.seek(to: .zero) }
            player.play()
        case .pause:
            player.pause()
        case .seek(let position):
            guard let duration = status.duration, position <= duration else { return }
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        case .stop:
            clearPlayer()
        default:
            break
        }
    }

    /// Ends the simulation when its screen closes.
    func stop() {
        discovery?.cancel()
        discovery = nil
        clearPlayer()
        phase = .searching
        message = ""
    }

    private func clearPlayer() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTitle = nil
    }
}
