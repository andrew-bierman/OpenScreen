import Foundation
import Testing
@testable import CastCore

/// Replays `Fixtures/Protocol/session-reconciliation.json`, which `WebReceiver` also replays, so that every
/// receiver answers a phone the same way.
@Suite("Session reconciliation vectors")
struct SessionVectorTests {
    /// `SessionCommandMetadata` in `ReceiverWire.swift` belongs to the apps. This has the same wire form.
    private struct Metadata: Decodable {
        let sessionID: SessionID
        let expectedRevision: SessionRevision?
        let operationID: OperationID
        let takeover: Bool
    }

    private enum Outcome: Decodable, Equatable {
        case applied
        case duplicate
        case rejected(SessionRejectionReason)

        init(_ outcome: SessionResponseOutcome) {
            switch outcome {
            case .applied: self = .applied
            case .duplicate: self = .duplicate
            case .rejected(let reason): self = .rejected(reason)
            }
        }
    }

    private struct Expectation: Decodable {
        let outcome: Outcome
        let revision: UInt64
        let activeController: String?
        let queueCount: Int
        let acknowledgedOperationID: String?
    }

    private struct Step: Decodable {
        let controller: String
        let disconnect: Bool?
        let command: ReceiverCommand?
        let sessionCommand: Metadata?
        let expect: Expectation?
    }

    private struct Scenario: Decodable {
        let name: String
        let sessionID: String
        let steps: [Step]
    }

    private struct Fixture: Decodable {
        let scenarios: [Scenario]
    }

    @Test func authorityMatchesSharedVectors() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Protocol/session-reconciliation.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(!fixture.scenarios.isEmpty)

        for scenario in fixture.scenarios {
            var authority = ReceiverSessionAuthority(sessionID: SessionID(scenario.sessionID), maxQueueItems: 100)
            for (index, step) in scenario.steps.enumerated() {
                let label = Comment(rawValue: "\(scenario.name), step \(index + 1)")
                let controller = ControllerID(step.controller)
                if step.disconnect == true {
                    disconnect(controller, from: &authority)
                    continue
                }
                let command = try #require(step.command, label)
                let expected = try #require(step.expect, label)
                let response = execute(command, by: controller, metadata: step.sessionCommand, on: &authority)
                #expect(Outcome(response.outcome) == expected.outcome, label)
                #expect(response.snapshot.revision.value == expected.revision, label)
                #expect(response.snapshot.activeControllerID?.rawValue == expected.activeController, label)
                #expect(response.snapshot.queue.items.count == expected.queueCount, label)
                if let acknowledged = expected.acknowledgedOperationID {
                    #expect(response.acknowledgedOperationID?.rawValue == acknowledged, label)
                }
            }
        }
    }

    /// The session part of `ReceiverHost.executeSessionCommand`.
    private func execute(_ command: ReceiverCommand, by controller: ControllerID, metadata: Metadata?,
                         on authority: inout ReceiverSessionAuthority) -> SessionResponse {
        let session = metadata?.sessionID ?? authority.sessionID
        let operation = metadata?.operationID ?? OperationID()
        if metadata?.takeover == true {
            let previousOwner = authority.activeControllerID
            let takeover = authority.takeover(by: controller, sessionID: session,
                                              operationID: OperationID("takeover:\(operation.rawValue)"))
            guard case .applied = takeover.outcome else { return takeover }
            if PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: previousOwner, newOwner: controller) {
                authority.removePrivateItems()
            }
        }
        return authority.apply(SessionCommandEnvelope(
            sessionID: session,
            expectedRevision: metadata?.takeover == true ? nil : metadata?.expectedRevision,
            operationID: operation,
            controllerID: controller,
            command: command
        ))
    }

    /// The session part of `ReceiverHost.controllerDisconnected`.
    private func disconnect(_ controller: ControllerID, from authority: inout ReceiverSessionAuthority) {
        let owner = authority.activeControllerID
        authority.releaseOwnership(ifHeldBy: controller)
        if PrivateSessionCleanupPolicy.shouldCleanUpOnDisconnect(disconnecting: controller, owner: owner) {
            authority.removePrivateItems()
        }
    }
}
