import Foundation
import Network
import Observation
import CastCore

struct PendingApproval: Identifiable, Equatable {
    let id: UUID
    let name: String
    let fingerprint: String
}

@MainActor @Observable
final class ReceiverApprovalServer {
    private(set) var pending: PendingApproval?
    private(set) var isListening = false
    private(set) var isAdvertised = false
    private(set) var message = "Ready to connect"
    private(set) var port: UInt16?
    var onCommand: ((ReceiverCommand) -> ReceiverStatus?)?
    var onSessionCommand: ((ReceiverCommand, ControllerID, SessionCommandMetadata?) -> (ReceiverStatus, SessionResponseWire?)?)?
    var onControllerDisconnected: ((ControllerID) -> Void)?
    var statusProvider: (() -> ReceiverStatus?)?
    /// Per-controller status; takes precedence over `statusProvider` so private titles can be withheld from non-owners.
    var viewerStatusProvider: ((ControllerID) -> ReceiverStatus?)?

    private let identity: DeviceIdentity
    private let trustStore: DeviceTrustStore
    private let displayName: String
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var authorizedCount = 0
    private var pendingClientID: UUID?
    private static let askingMessage = "A phone is asking to connect"
    private var generation = UUID()
    private var admissionWindow = Date()
    private var admissions = 0
    private var publicationDeadline: Task<Void, Never>?

    private final class Client {
        let channel: SecureReceiverChannel
        var hello: PairingHello?
        var authorized = false
        let expiresAt = Date().addingTimeInterval(30)
        var timeout: Task<Void, Never>?
        init(channel: SecureReceiverChannel) { self.channel = channel }
    }

    init(identity: DeviceIdentity, trustStore: DeviceTrustStore, displayName: String) {
        self.identity = identity
        self.trustStore = trustStore
        var bounded = ""
        var utf8Count = 0
        for scalar in displayName.unicodeScalars {
            guard !CharacterSet.controlCharacters.contains(scalar) else { continue }
            let scalarBytes = scalar.utf8.count
            guard utf8Count + scalarBytes <= 64 else { break }
            bounded.unicodeScalars.append(scalar)
            utf8Count += scalarBytes
        }
        self.displayName = bounded.isEmpty ? "OpenScreen TV" : bounded
    }

    func start(port: NWEndpoint.Port = .any) {
        guard listener == nil else { return }
        let current = UUID()
        generation = current
        do {
            let newListener = try NWListener(using: SecureReceiverChannel.approvalParameters(identity: identity), on: port)
            newListener.service = NWListener.Service(name: displayName, type: ReceiverWire.approvalService,
                txtRecord: NWTXTRecord(["id": identity.fingerprint, "version": "2"]))
            newListener.serviceRegistrationUpdateHandler = { [weak self] change in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    switch change {
                    case .add:
                        self.isAdvertised = true
                        self.publicationDeadline?.cancel()
                        if self.clients.isEmpty { self.message = "Ready to connect" }
                    case .remove:
                        self.isAdvertised = false
                        self.message = "Local discovery is unavailable. Check your network and try again."
                    @unknown default: break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current, self.listener != nil else {
                        connection.cancel(); return
                    }
                    self.admit(connection)
                }
            }
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    switch state {
                    case .ready:
                        self.isListening = true
                        self.port = newListener?.port?.rawValue
                        if !self.isAdvertised {
                            self.message = "Starting local discovery…"
                            self.publicationDeadline = Task { [weak self] in
                                try? await Task.sleep(for: .seconds(8))
                                guard !Task.isCancelled, let self, self.generation == current, !self.isAdvertised else { return }
                                self.message = "Local discovery is unavailable. Check your network and try again."
                            }
                        }
                    case .failed:
                        self.stop()
                        self.message = "Could not start local discovery. Try again."
                    default: break
                    }
                }
            }
            listener = newListener
            newListener.start(queue: .main)
        } catch { message = "Could not start local discovery. Try again." }
    }

    func stop() {
        generation = UUID()
        listener?.cancel()
        listener = nil
        isListening = false
        isAdvertised = false
        publicationDeadline?.cancel()
        port = nil
        pending = nil
        pendingClientID = nil
        let existing = Array(clients.values)
        clients.removeAll()
        authorizedCount = 0
        for client in existing { client.timeout?.cancel(); client.channel.cancel() }
        // A stopped or failed listener disconnects its phones too, so their ownership and private content must go.
        let disconnected = Set(existing.filter(\.authorized).compactMap(\.channel.peerFingerprint))
        for fingerprint in disconnected { onControllerDisconnected?(ControllerID(fingerprint)) }
    }

    // The UI token is server-owned and bound to one connection, never the peer wire request ID.
    func approvePending(requestID: UUID) {
        guard pending?.id == requestID else { return }
        guard let id = pendingClientID, let client = clients[id], Date() < client.expiresAt, let hello = client.hello,
              let request = pending, request.id == id,
              request.fingerprint == client.channel.peerFingerprint else { return }
        do {
            try Self.persistApproval(request, in: trustStore) {
                authorize(id, client: client, hello: hello)
            }
        } catch {
            message = "Could not remember this phone. Remove a saved phone or try again."
            reject(id, decision: .declined)
        }
    }

    // Keep authorization behind successful persistence; independently testable without a transport.
    static func persistApproval(_ request: PendingApproval, in trustStore: DeviceTrustStore,
                                authorize: () -> Void) throws {
        try trustStore.remember(fingerprint: request.fingerprint, name: request.name)
        authorize()
    }

    func declinePending(requestID: UUID) {
        guard pending?.id == requestID else { return }
        guard let id = pendingClientID else { return }
        reject(id, decision: .declined)
    }

    func forget(fingerprint: String) {
        do { try trustStore.forget(fingerprint: fingerprint) }
        catch { message = "Could not remove this phone. Try again."; return }
        closeClients { $0.channel.peerFingerprint == fingerprint }
    }

    func forgetAll() {
        do { try trustStore.forgetAll() }
        catch { message = "Could not remove saved phones. Try again."; return }
        closeClients { _ in true }
    }

    func broadcastStatus() {
        guard !clients.isEmpty else { return }
        for client in clients.values where client.authorized {
            if let status = status(for: client) { client.channel.send(ReceiverPacket(status: status)) }
        }
    }

    private func status(for client: Client) -> ReceiverStatus? {
        if let viewerStatusProvider, let fingerprint = client.channel.peerFingerprint {
            return viewerStatusProvider(ControllerID(fingerprint))
        }
        return statusProvider?()
    }

    private func admit(_ connection: NWConnection) {
        let now = Date()
        if now.timeIntervalSince(admissionWindow) >= 30 {
            admissionWindow = now; admissions = 0
        }
        guard clients.count < 4, admissions < 12 else { connection.cancel(); return }
        admissions += 1
        let id = UUID()
        let channel = SecureReceiverChannel(connection: connection)
        let client = Client(channel: channel)
        clients[id] = client
        channel.onPacket = { [weak self] packet in self?.receive(packet, from: id) }
        channel.onState = { [weak self] state in
            if state.hasPrefix("Disconnected") { self?.remove(id) }
        }
        client.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.reject(id, decision: .declined)
        }
        channel.start()
    }

    private func receive(_ packet: ReceiverPacket, from id: UUID) {
        guard let client = clients[id], (client.authorized || Date() < client.expiresAt),
              let fingerprint = client.channel.peerFingerprint else {
            remove(id); return
        }
        let fieldCount = (packet.hello != nil ? 1 : 0)
            + (packet.approval != nil ? 1 : 0)
            + (packet.command != nil ? 1 : 0)
            + (packet.status != nil ? 1 : 0)
        guard fieldCount == 1 else { remove(id); return }
        if packet.sessionCommand != nil && packet.command == nil { remove(id); return }
        if packet.sessionResponse != nil && packet.status == nil { remove(id); return }
        if let hello = packet.hello {
            guard hello.isValid, client.hello == nil else { remove(id); return }
            client.hello = hello
            if trustStore.contains(fingerprint: fingerprint), !hello.requiresApproval {
                authorize(id, client: client, hello: hello)
            } else {
                guard pending == nil else { reject(id, decision: .busy); return }
                pending = PendingApproval(id: id, name: hello.displayName, fingerprint: fingerprint)
                pendingClientID = id
                message = Self.askingMessage
                respond(client, hello: hello, decision: .waiting)
            }
            return
        }
        guard client.authorized, trustStore.contains(fingerprint: fingerprint),
              let command = packet.command, command.isValid else { remove(id); return }
        // ControllerID is always derived from the authenticated TLS peer fingerprint, never from the wire payload.
        let controllerID = ControllerID(fingerprint)
        if let onSessionCommand, let result = onSessionCommand(command, controllerID, packet.sessionCommand) {
            client.channel.send(ReceiverPacket(status: result.0, sessionResponse: result.1))
        } else if let status = onCommand?(command) {
            client.channel.send(ReceiverPacket(status: status))
        }
    }

    private func authorize(_ id: UUID, client: Client, hello: PairingHello) {
        guard clients[id] === client, Date() < client.expiresAt else { remove(id); return }
        if !client.authorized {
            client.authorized = true
            authorizedCount += 1
        }
        client.timeout?.cancel()
        if pendingClientID == id { pending = nil; pendingClientID = nil }
        message = "Connected"
        respond(client, hello: hello, decision: .accepted)
        if let status = status(for: client) { client.channel.send(ReceiverPacket(status: status)) }
    }

    private func respond(_ client: Client, hello: PairingHello, decision: PairingDecision) {
        client.channel.send(ReceiverPacket(approval: PairingResponse(requestID: hello.requestID,
            decision: decision, receiverFingerprint: identity.fingerprint, name: displayName)))
    }

    private func reject(_ id: UUID, decision: PairingDecision) {
        guard let client = clients[id] else { return }
        if let hello = client.hello { respond(client, hello: hello, decision: decision) }
        // Send completion precedes orderly cancellation; bound the drain if a peer stops reading.
        if client.authorized {
            client.authorized = false
            authorizedCount = max(0, authorizedCount - 1)
        }
        client.timeout?.cancel()
        client.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.remove(id)
        }
        if pendingClientID == id { endPendingRequest() }
        client.channel.connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { [weak self] _ in Task { @MainActor in self?.remove(id) } })
    }

    /// Another phone can still be connected, so the message goes back to describing that one.
    private func endPendingRequest() {
        pending = nil
        pendingClientID = nil
        guard message == Self.askingMessage else { return }
        message = authorizedCount > 0 ? "Connected" : "Ready to connect"
    }

    private func closeClients(where matches: (Client) -> Bool) {
        for id in clients.compactMap({ matches($0.value) ? $0.key : nil }) { remove(id) }
    }

    private func remove(_ id: UUID) {
        guard let client = clients.removeValue(forKey: id) else { return }
        let wasAuthorized = client.authorized
        if wasAuthorized {
            authorizedCount = max(0, authorizedCount - 1)
        }
        let disconnectedFingerprint = wasAuthorized ? client.channel.peerFingerprint : nil
        client.timeout?.cancel()
        if pendingClientID == id { endPendingRequest() }
        client.channel.cancel()
        if let disconnectedFingerprint,
           !clients.values.contains(where: { $0.authorized && $0.channel.peerFingerprint == disconnectedFingerprint }) {
            onControllerDisconnected?(ControllerID(disconnectedFingerprint))
        }
        if clients.isEmpty { message = isAdvertised ? "Ready to connect" : "Local discovery is unavailable. Check your network and try again." }
    }
}
