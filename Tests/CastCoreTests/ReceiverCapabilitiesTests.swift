import Foundation
import Testing
@testable import CastCore

@Suite("ReceiverCapabilities and Protocol Fixtures")
struct ReceiverCapabilitiesTests {
    private static var protocolFixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Protocol", isDirectory: true)
    }

    @Test func receiverFamilyPresetsExposeExpectedCapabilities() {
        #expect(ReceiverCapabilities.appleTV.family == .appleTV)
        #expect(ReceiverCapabilities.appleTV.supports(.hls))
        #expect(ReceiverCapabilities.appleTV.supports(.progressive))
        #expect(!ReceiverCapabilities.appleTV.supports(.dash))
        #expect(ReceiverCapabilities.appleTV.supportsMultiview)
        #expect(ReceiverCapabilities.appleTV.supportsQueueRevision)
        #expect(ReceiverCapabilities.appleTV.maxMultiviewTiles == 4)

        #expect(ReceiverCapabilities.googleCast.family == .googleCast)
        #expect(ReceiverCapabilities.googleCast.supports(.dash))
        #expect(!ReceiverCapabilities.googleCast.supportsMultiview)
        #expect(!ReceiverCapabilities.googleCast.supportsQueueRevision)
        #expect(ReceiverCapabilities.googleCast.maxMultiviewTiles == 1)

        #expect(ReceiverCapabilities.androidTV.family == .androidTV)
        #expect(ReceiverCapabilities.androidTV.supports(.dash))
        #expect(ReceiverCapabilities.androidTV.supportsMultiview)
        #expect(ReceiverCapabilities.androidTV.supportsQueueRevision)
        #expect(ReceiverCapabilities.androidTV.maxMultiviewTiles == 4)

        #expect(ReceiverCapabilities.webReceiver.family == .webReceiver)
        #expect(ReceiverCapabilities.webReceiver.supports(.hls))
        #expect(ReceiverCapabilities.webReceiver.supports(.progressive))
        #expect(!ReceiverCapabilities.webReceiver.supports(.dash))
        #expect(ReceiverCapabilities.webReceiver.supportsMultiview)
        #expect(ReceiverCapabilities.webReceiver.supportsSubtitles)
        #expect(ReceiverCapabilities.webReceiver.supportsQueueRevision)
        #expect(ReceiverCapabilities.webReceiver.maxMultiviewTiles == 4)

        for family in ReceiverFamily.allCases {
            let preset = ReceiverCapabilities.forFamily(family)
            #expect(preset.family == family)
            #expect(!preset.browserCredentials)
            #expect(preset.directPlayback)
            #expect(preset.protocolVersion == 2)
        }
    }

    @Test func capabilitiesRoundTripThroughJSON() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for family in ReceiverFamily.allCases {
            let original = ReceiverCapabilities.forFamily(family)
            let data = try encoder.encode(original)
            let decoded = try decoder.decode(ReceiverCapabilities.self, from: data)
            #expect(decoded == original)
        }
    }

    @Test func goldenCapabilitiesFixtureMatchesPresets() throws {
        struct CapabilitiesFixture: Decodable {
            let protocolVersion: Int
            let capabilities: [ReceiverCapabilities]
        }

        let url = Self.protocolFixturesDirectory.appendingPathComponent("receiver-capabilities.json")
        let data = try Data(contentsOf: url)
        let fixture = try JSONDecoder().decode(CapabilitiesFixture.self, from: data)

        #expect(fixture.protocolVersion == 2)
        #expect(fixture.capabilities.count == ReceiverFamily.allCases.count)

        for entry in fixture.capabilities {
            #expect(entry == ReceiverCapabilities.forFamily(entry.family))
        }
    }

    @Test func goldenCommandsFixtureMatchesReceiverCommandValidation() throws {
        struct CommandVector: Decodable {
            let name: String
            let valid: Bool
            let command: ReceiverCommand
        }
        struct CommandsFixture: Decodable {
            let protocolVersion: Int
            let vectors: [CommandVector]
        }

        let url = Self.protocolFixturesDirectory.appendingPathComponent("receiver-commands.json")
        let data = try Data(contentsOf: url)
        let fixture = try JSONDecoder().decode(CommandsFixture.self, from: data)

        #expect(fixture.protocolVersion == 2)
        #expect(!fixture.vectors.isEmpty)

        for vector in fixture.vectors {
            #expect(vector.command.isValid == vector.valid, "Mismatch for vector \(vector.name)")
            if vector.valid {
                #expect(ReceiverWireLimit.fits(vector.command), "Expected \(vector.name) to fit wire limit")
            }
        }
    }
}
