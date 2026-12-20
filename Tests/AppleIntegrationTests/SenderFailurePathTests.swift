import XCTest
import Network
import Security
import CastCore
@testable import OpenScreen

@MainActor
private final class RogueReceiverServer {
    let identity: DeviceIdentity
    let displayName: String
    private var listener: NWListener?
    private var channels: [SecureReceiverChannel] = []
    private(set) var isListening = false
    private(set) var isAdvertised = false
    private(set) var receivedCommands: [ReceiverCommand] = []
    var onHello: ((SecureReceiverChannel, PairingHello) -> Void)?

    init(identity: DeviceIdentity, displayName: String) {
        self.identity = identity
        self.displayName = displayName
    }

    func start() throws {
        guard listener == nil else { return }
        let newListener = try NWListener(using: SecureReceiverChannel.approvalParameters(identity: identity), on: .any)
        newListener.service = NWListener.Service(
            name: displayName,
            type: ReceiverWire.approvalService,
            txtRecord: NWTXTRecord(["id": identity.fingerprint, "version": "2"])
        )
        newListener.serviceRegistrationUpdateHandler = { [weak self] change in
            Task { @MainActor in
                guard let self else { return }
                if case .add = change { self.isAdvertised = true }
            }
        }
        newListener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                if case .ready = state { self.isListening = true }
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.listener != nil else { connection.cancel(); return }
                let channel = SecureReceiverChannel(connection: connection)
                self.channels.append(channel)
                channel.onPacket = { [weak self, weak channel] packet in
                    guard let self, let channel else { return }
                    if let hello = packet.hello {
                        self.onHello?(channel, hello)
                    } else if let command = packet.command {
                        self.receivedCommands.append(command)
                    }
                }
                channel.start()
            }
        }
        listener = newListener
        newListener.start(queue: .main)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        channels.forEach { $0.cancel() }
        channels.removeAll()
        isListening = false
        isAdvertised = false
    }
}

@MainActor
private struct MalformedResponseCase {
    let label: String
    let expectedMessage: String
    let respond: @MainActor (SecureReceiverChannel, PairingHello) -> Void
}

@MainActor
final class SenderFailurePathTests: XCTestCase {
    func testSenderRejectsMalformedAndUnexpectedReceiverPackets() async throws {
        let tvIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Rogue TV")
        let phoneIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test Phone")
        let cases: [MalformedResponseCase] = [
            MalformedResponseCase(label: "unexpected command packet", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, _ in
                channel.send(ReceiverPacket(command: .pause))
            },
            MalformedResponseCase(label: "unexpected hello packet", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                channel.send(ReceiverPacket(hello: PairingHello(requestID: hello.requestID, displayName: "Rogue TV", requiresApproval: false)))
            },
            MalformedResponseCase(label: "premature status before approval", expectedMessage: "TV sent data before approval. Select it to try again.") { channel, _ in
                channel.send(ReceiverPacket(status: ReceiverStatus(phase: "Playing", queueCount: 1)))
            },
            MalformedResponseCase(label: "empty packet before approval", expectedMessage: "TV sent data before approval. Select it to try again.") { channel, _ in
                channel.send(ReceiverPacket())
            },
            MalformedResponseCase(label: "combined approval and status in one packet", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                let response = PairingResponse(requestID: hello.requestID, decision: .accepted,
                                               receiverFingerprint: tvIdentity.fingerprint, name: "Rogue TV")
                channel.send(ReceiverPacket(approval: response, status: ReceiverStatus(phase: "Playing")))
            },
            MalformedResponseCase(label: "mismatched requestID", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, _ in
                let response = PairingResponse(requestID: UUID(), decision: .accepted,
                                               receiverFingerprint: tvIdentity.fingerprint, name: "Rogue TV")
                channel.send(ReceiverPacket(approval: response))
            },
            MalformedResponseCase(label: "mismatched receiverFingerprint", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                let response = PairingResponse(requestID: hello.requestID, decision: .accepted,
                                               receiverFingerprint: String(repeating: "f", count: 64), name: "Rogue TV")
                channel.send(ReceiverPacket(approval: response))
            },
            MalformedResponseCase(label: "invalid protocolVersion", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                let response = PairingResponse(protocolVersion: 1, requestID: hello.requestID, decision: .accepted,
                                               receiverFingerprint: tvIdentity.fingerprint, name: "Rogue TV")
                channel.send(ReceiverPacket(approval: response))
            },
            MalformedResponseCase(label: "invalid receiver name with newline", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                let response = PairingResponse(requestID: hello.requestID, decision: .accepted,
                                               receiverFingerprint: tvIdentity.fingerprint, name: "Rogue\nTV")
                channel.send(ReceiverPacket(approval: response))
            },
            MalformedResponseCase(label: "duplicate accepted response instead of status", expectedMessage: "Unexpected pairing response. Select your TV to try again.") { channel, hello in
                let response = PairingResponse(requestID: hello.requestID, decision: .accepted,
                                               receiverFingerprint: tvIdentity.fingerprint, name: "Rogue TV")
                channel.send(ReceiverPacket(approval: response))
                channel.send(ReceiverPacket(approval: response))
            },
            MalformedResponseCase(label: "malformed non-JSON wire payload", expectedMessage: "Connection ended. Select your TV to reconnect.") { channel, _ in
                let invalidJSON = Data("not-valid-json{{{".utf8)
                var length = UInt32(invalidJSON.count).bigEndian
                let frame = withUnsafeBytes(of: &length) { Data($0) } + invalidJSON
                channel.connection.send(content: frame, completion: .contentProcessed { _ in })
            },
            MalformedResponseCase(label: "oversized wire length header", expectedMessage: "Connection ended. Select your TV to reconnect.") { channel, _ in
                var length = UInt32(ReceiverWire.maximum + 1).bigEndian
                let header = withUnsafeBytes(of: &length) { Data($0) }
                channel.connection.send(content: header, completion: .contentProcessed { _ in })
            }
        ]

        for testCase in cases {
            let trust = try DeviceTrustStore(namespace: "org.openscreen.tests.sender-failure.trust", inMemory: true)
            let name = "OpenScreen rogue \(UUID().uuidString)"
            let server = RogueReceiverServer(identity: tvIdentity, displayName: name)
            var sawHello = false
            server.onHello = { channel, hello in
                sawHello = true
                testCase.respond(channel, hello)
            }
            let model = NativeReceiverModel(
                trustNamespace: "org.openscreen.tests.sender-failure.trust",
                trustStore: trust,
                identity: phoneIdentity
            )
            defer { model.cancelPairing(); model.stopDiscovery(); server.stop() }
            try server.start()
            try await waitUntil(testCase.label) { server.isListening && server.isAdvertised }
            model.search()
            try await waitUntil(testCase.label) { model.destinations.contains { NativeReceiverModel.name($0) == name } }
            let destination = try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name })
            model.connect(to: destination)
            try await waitUntil(testCase.label) { sawHello && !model.awaitingApproval }
            XCTAssertFalse(model.connected, "Case '\(testCase.label)' must not connect")
            XCTAssertNil(model.status, "Case '\(testCase.label)' must not expose status")
            XCTAssertEqual(model.message, testCase.expectedMessage, "Case '\(testCase.label)' message mismatch")
            if testCase.label == "duplicate accepted response instead of status" {
                XCTAssertEqual(trust.records.map(\.fingerprint), [tvIdentity.fingerprint])
                XCTAssertTrue(server.receivedCommands.allSatisfy { $0 == .status })
            } else {
                XCTAssertTrue(trust.records.isEmpty, "Case '\(testCase.label)' must not persist trust")
                XCTAssertTrue(server.receivedCommands.isEmpty, "Case '\(testCase.label)' must not send commands")
            }
        }
    }

    func testSenderTrustStoreWriteFailureAbortsConnectionAndPreservesExistingTrust() async throws {
        let tvIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test TV")
        let phoneIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test Phone")
        let existingTVFingerprint = String(repeating: "a", count: 64)
        var shouldFailWrite = false
        var writeAttempts = 0
        var persistedData: Data?
        let trust = try DeviceTrustStore(namespace: "org.openscreen.tests.sender-failure.write", persistenceWriter: { data in
            writeAttempts += 1
            if shouldFailWrite { throw DeviceTrustError.keychain(errSecNotAvailable) }
            persistedData = data
        })
        try trust.remember(fingerprint: existingTVFingerprint, name: "Existing TV")
        let originalRecords = trust.records
        let originalData = try XCTUnwrap(persistedData)

        shouldFailWrite = true
        let name = "OpenScreen write-fail \(UUID().uuidString)"
        let server = RogueReceiverServer(identity: tvIdentity, displayName: name)
        var sawHello = false
        server.onHello = { channel, hello in
            sawHello = true
            let response = PairingResponse(requestID: hello.requestID, decision: .accepted,
                                           receiverFingerprint: tvIdentity.fingerprint, name: "New TV")
            channel.send(ReceiverPacket(approval: response))
        }
        let model = NativeReceiverModel(
            trustNamespace: "org.openscreen.tests.sender-failure.write",
            trustStore: trust,
            identity: phoneIdentity
        )
        defer { model.cancelPairing(); model.stopDiscovery(); server.stop() }
        try server.start()
        try await waitUntil("write-failure server ready") { server.isListening && server.isAdvertised }
        model.search()
        try await waitUntil("write-failure discovery") { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        let destination = try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name })
        model.connect(to: destination)
        try await waitUntil("write-failure handled") { sawHello && !model.awaitingApproval }

        XCTAssertEqual(writeAttempts, 2)
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)
        XCTAssertEqual(model.message, "Pairing information could not be saved. Try again.")
        XCTAssertFalse(trust.contains(fingerprint: tvIdentity.fingerprint))
        XCTAssertEqual(trust.records, originalRecords)
        XCTAssertEqual(persistedData, originalData)
        XCTAssertTrue(server.receivedCommands.isEmpty, "Failed trust persistence must prevent sending status/control commands")

        // Failed forgetTV must also preserve existing trust and report the failure message.
        model.forgetTV(fingerprint: existingTVFingerprint)
        XCTAssertEqual(writeAttempts, 3)
        XCTAssertEqual(trust.records, originalRecords)
        XCTAssertEqual(persistedData, originalData)
        XCTAssertEqual(model.message, "Could not forget this TV. Unlock your phone and try again.")
    }

    private func waitUntil(_ label: String, _ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Sender failure fixture timed out waiting for: \(label)")
        throw NSError(domain: "SenderFailureFixtureTimeout", code: 1)
    }
}
