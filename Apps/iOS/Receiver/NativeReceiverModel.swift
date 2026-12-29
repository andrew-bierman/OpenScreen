import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class NativeReceiverModel {
    enum Mode { case approval, legacyTest }
    typealias IdentityLoader = @Sendable (String) throws -> DeviceIdentity
    typealias TrustRecordsLoader = @Sendable (String, Bool) throws -> [TrustedDevice]

    var destinations: [NWBrowser.Result] = []
    var message = "Searching for TVs on your local network…"
    // Retained only for isolated V1 transport regression tests, never exposed in product UI.
    var code = ""
    var selected: NWBrowser.Result?
    var connected = false
    var awaitingApproval = false
    var hasPrivateSources = false
    var hasControllerConflict = false
    var status: ReceiverStatus?
    var seek = RemoteSeekState()
    @ObservationIgnored var isDraggingSeek = false
    @ObservationIgnored var draggedItemID: UUID?
    let mode: Mode
    let identityNamespace: String
    let trustNamespace: String
    private let inMemoryTrust: Bool
    let injectedIdentity: DeviceIdentity?
    let identityLoader: IdentityLoader
    private let trustRecordsLoader: TrustRecordsLoader
    var trust: DeviceTrustStore?
    private var trustLoad: Task<[TrustedDevice], Error>?
    private var discoveryDeadline: Task<Void, Never>?
    var approvalDeadline: Task<Void, Never>?
    var sessionReplyDeadline: Task<Void, Never>?
    /// Shown in place of status text until the next command, so the 1 Hz status broadcasts do not erase it.
    var pendingDropNotice: String?
    private var browser: NWBrowser?
    private var discoveryID = UUID()
    var channel: SecureReceiverChannel?
    var requestID: UUID?
    var accepted = false
    var accepting = false
    var pendingStatus: ReceiverPacket?
    var selectedFingerprint: String?
    /// The TV whose connection ended without the person asking. Kept in memory only, and never set after a private session.
    var lostTV: (fingerprint: String, name: String)?
    /// True while discovery looks for `lostTV` on behalf of `reconnect()`.
    var isFindingLostTV = false
    var reconciler = SenderSessionReconciler()
    var sessionID: SessionID?
    var preSessionGate = PreSessionCommandGate()
    var commandQueue: [(command: ReceiverCommand, isPrivate: Bool, takeover: Bool)] = []
    var inFlightCommand: (envelope: SessionCommandEnvelope, isPrivate: Bool, takeover: Bool, retriesRemaining: Int)?

    init(mode: Mode = .approval,
         identityNamespace: String = "org.openscreen.phone.identity.v2",
         trustNamespace: String = "org.openscreen.phone.trust.v2",
         inMemoryTrust: Bool = false,
         trustStore: DeviceTrustStore? = nil,
         identity: DeviceIdentity? = nil,
         identityLoader: @escaping IdentityLoader = { try DeviceIdentity.load(namespace: $0) },
         trustRecordsLoader: @escaping TrustRecordsLoader = { try DeviceTrustStore.loadRecords(namespace: $0, inMemory: $1) }) {
        self.mode = mode
        self.identityNamespace = identityNamespace
        self.trustNamespace = trustNamespace
        self.inMemoryTrust = inMemoryTrust
        self.injectedIdentity = identity
        self.identityLoader = identityLoader
        self.trustRecordsLoader = trustRecordsLoader
        if let trustStore {
            self.trust = trustStore
        } else if mode == .approval {
            beginLoadingTrust()
        }
    }

    /// Launch must not block the main actor on Keychain reads, so trust is loaded off-main and
    /// published when ready; `finishConnect` awaits the same task before deciding reconnect state.
    private func beginLoadingTrust() {
        let namespace = trustNamespace
        let inMemory = inMemoryTrust
        let loader = trustRecordsLoader
        let task = Task { () throws -> [TrustedDevice] in
            try await Task.detached(priority: .userInitiated) {
                try loader(namespace, inMemory)
            }.value
        }
        trustLoad = task
        Task { [weak self] in
            do {
                let records = try await task.value
                guard let self, self.trust == nil else { return }
                self.trust = try DeviceTrustStore(namespace: namespace, preloadedRecords: records, inMemory: inMemory)
            } catch {
                guard let self, self.trust == nil else { return }
                self.message = "Unable to read secure pairing information. Unlock your phone and try again."
            }
        }
    }

    func resolvedTrust() async throws -> DeviceTrustStore {
        if let trust { return trust }
        let namespace = trustNamespace
        let inMemory = inMemoryTrust
        let records: [TrustedDevice]
        if let trustLoad {
            records = try await trustLoad.value
        } else {
            let loader = trustRecordsLoader
            records = try await Task.detached(priority: .userInitiated) {
                try loader(namespace, inMemory)
            }.value
        }
        let store = try DeviceTrustStore(namespace: namespace, preloadedRecords: records, inMemory: inMemory)
        if trust == nil { trust = store }
        return store
    }

    var canReconnect: Bool { lostTV != nil && !connected && !awaitingApproval }

    /// Goes back to the TV that was lost. It connects as choosing that TV does, so it only asks for status and never starts playback.
    func reconnect() {
        guard canReconnect, let lostTV else { return }
        if let destination = destinations.first(where: { Self.fingerprint($0) == lostTV.fingerprint }) {
            connect(to: destination)
        } else if let selected, Self.fingerprint(selected) == lostTV.fingerprint {
            connect(to: selected)
        } else {
            isFindingLostTV = true
            search()
        }
    }

    /// Keeps looking for a lost TV, because opening the receiver panel starts its own search.
    func search() {
        endDiscovery()
        destinations = []
        if !awaitingApproval && !connected { message = searchingMessage }
        let generation = UUID()
        discoveryID = generation
        let service = mode == .approval ? ReceiverWire.approvalService : ReceiverWire.service
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.discoveryID == generation else { return }
                self.destinations = results.sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
                guard !self.awaitingApproval && !self.connected else { return }
                if self.isFindingLostTV, let lostTV = self.lostTV {
                    if let found = self.destinations.first(where: { Self.fingerprint($0) == lostTV.fingerprint }) {
                        self.connect(to: found)
                    }
                    return
                }
                self.message = results.isEmpty ? "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings." : "Choose your TV. Approve the first connection on its screen."
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in
                    guard let self, self.discoveryID == generation, !self.awaitingApproval && !self.connected else { return }
                    self.isFindingLostTV = false
                    self.message = "Discovery failed. Check Wi-Fi and Local Network access in Settings, then search again."
                }
            }
        }
        self.browser = browser
        browser.start(queue: .main)
        discoveryDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.discoveryID == generation,
                  !self.awaitingApproval && !self.connected else { return }
            if self.isFindingLostTV, let lostTV = self.lostTV {
                self.isFindingLostTV = false
                self.message = "Could not find \(lostTV.name). Check that it is on and on the same Wi-Fi."
                return
            }
            guard self.destinations.isEmpty else { return }
            self.message = "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings. Then search again."
        }
    }

    private var searchingMessage: String {
        if isFindingLostTV, let lostTV { return "Looking for \(lostTV.name)…" }
        return "Searching for TVs on your local network…"
    }

    func stopDiscovery() {
        endDiscovery()
        isFindingLostTV = false
    }

    private func endDiscovery() {
        discoveryID = UUID()
        discoveryDeadline?.cancel()
        browser?.cancel()
        browser = nil
    }

    static func name(_ result: NWBrowser.Result) -> String {
        if case .service(let name, _, _, _) = result.endpoint { return name }
        return "Local TV"
    }

    static func fingerprint(_ result: NWBrowser.Result) -> String? {
        guard case .bonjour(let record) = result.metadata,
              let id = record.dictionary["id"], id.count == 64,
              id.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return id
    }

    static func identityHint(_ result: NWBrowser.Result) -> String {
        fingerprint(result).map { String($0.prefix(6)).uppercased() } ?? "Unavailable"
    }
}
