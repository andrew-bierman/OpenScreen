import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class NativeReceiverModel {
    var destinations: [NWBrowser.Result] = []
    var message = "Searching for TVs on your local network…"
    var code = ""
    var selected: NWBrowser.Result?
    var connected = false
    private(set) var hasPrivateSources = false
    var status: ReceiverStatus?
    var seekPosition = 0.0
    private var discoveryDeadline: Task<Void, Never>?
    private var browser: NWBrowser?
    private var channel: SecureReceiverChannel?
    func search() {
        browser?.cancel(); discoveryDeadline?.cancel()
        message = "Searching for TVs on your local network…"
        let browser = NWBrowser(for: .bonjour(type: ReceiverWire.service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.destinations = Array(results)
                self?.message = results.isEmpty ? "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings." : "Choose your TV, then enter its pairing code."
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { Task { @MainActor in self?.message = "Discovery failed. Check Wi-Fi and Local Network access in Settings, then retry." } }
        }
        self.browser = browser; browser.start(queue: .main)
        discoveryDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.destinations.isEmpty else { return }
            self.message = "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings. Then search again."
        }
    }
    func pair() {
        guard let selected, let key = PairingSecret.decode(code) else { message = "Enter all 32 hexadecimal characters shown on the TV."; return }
        channel?.cancel(); connected = false; status = nil; message = "Authenticating TV…"
        let channel = SecureReceiverChannel(connection: NWConnection(to: selected.endpoint, using: SecureReceiverChannel.parameters(key: key)))
        self.channel = channel
        channel.onState = { [weak self, weak channel] state in
            guard let self, self.channel === channel else { return }
            self.connected = state == "Connected"; self.message = state
            if self.connected { self.code = ""; channel?.send(ReceiverPacket(command: .status)) }
        }
        channel.onPacket = { [weak self, weak channel] packet in
            guard let self, self.channel === channel, let status = packet.status else { return }
            self.status = status; self.message = status.message ?? "TV reports: \(status.phase)"
        }
        channel.start()
    }
    func send(_ command: ReceiverCommand, isPrivate: Bool = false) {
        guard connected, let channel else { return }
        switch command {
        case .load: hasPrivateSources = isPrivate
        case .addView, .enqueue: hasPrivateSources = hasPrivateSources || isPrivate
        default: break
        }
        channel.send(ReceiverPacket(command: command))
    }
    func closePrivateSession() { if hasPrivateSources { cancelPairing() } }
    func cancelPairing() { channel?.cancel(); channel = nil; connected = false; code = ""; status = nil; seekPosition = 0; hasPrivateSources = false; message = "Pairing cancelled. Your selected source is retained." }
    func stopDiscovery() { discoveryDeadline?.cancel(); browser?.cancel(); browser = nil }
    static func name(_ result: NWBrowser.Result) -> String {
        if case .service(let name, _, _, _) = result.endpoint { return name }
        return "Local TV"
    }
}
