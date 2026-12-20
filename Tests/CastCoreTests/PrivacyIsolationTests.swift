import Foundation
import Testing
@testable import CastCore

@Suite("Privacy and Redaction Boundaries")
struct PrivacyIsolationTests {
    private static let publicPage = URL(string: "https://example.org/watch")!
    private static let privatePage = URL(string: "https://private.example.org/vault?session=secret-page-token#frag")!

    @Test func privateItemsAreIsolatedAndRemovedWithPhaseReset() throws {
        let publicFirst = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/public-1.m3u8?token=pub1")!,
            pageURL: Self.publicPage,
            title: "Public 1",
            isPrivate: false
        )
        let privateItem = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/private.m3u8?token=priv-secret")!,
            pageURL: Self.privatePage,
            title: "Private Tab Video",
            isPrivate: true
        )
        let publicSecond = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/public-2.mp4?token=pub2")!,
            pageURL: Self.publicPage,
            title: "Public 2",
            isPrivate: false
        )

        var mixedQueue = PlaybackQueue()
        let enqueuedPrivate = mixedQueue.enqueue(privateItem)
        let enqueuedPublic1 = mixedQueue.enqueue(publicFirst)
        let enqueuedPublic2 = mixedQueue.enqueue(publicSecond)
        #expect(enqueuedPrivate)
        #expect(enqueuedPublic1)
        #expect(enqueuedPublic2)
        mixedQueue.setPhase(.playing)

        mixedQueue.removePrivateItems()
        #expect(mixedQueue.items == [publicFirst, publicSecond])
        #expect(mixedQueue.current == publicFirst)
        #expect(mixedQueue.phase == .playing)

        var allPrivateQueue = PlaybackQueue()
        let enqueuedOnlyPrivate = allPrivateQueue.enqueue(privateItem)
        #expect(enqueuedOnlyPrivate)
        allPrivateQueue.setPhase(.playing)
        allPrivateQueue.removePrivateItems()
        #expect(allPrivateQueue.items.isEmpty)
        #expect(allPrivateQueue.current == nil)
        #expect(allPrivateQueue.phase == .idle)

        allPrivateQueue.fail("Temporary failure")
        allPrivateQueue.removePrivateItems()
        #expect(allPrivateQueue.phase == .idle)
    }

    @Test func removingLastPrivateItemByIDResetsPhaseToIdle() throws {
        let privateItem = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/private.mp4?sig=abc")!,
            pageURL: Self.privatePage,
            title: "Secret",
            isPrivate: true
        )
        var queue = PlaybackQueue()
        let enqueued = queue.enqueue(privateItem)
        #expect(enqueued)
        queue.setPhase(.loading)
        queue.remove(id: privateItem.id)
        #expect(queue.items.isEmpty)
        #expect(queue.phase == .idle)
    }

    @Test func safeURLRedactsCredentialsPortPathQueryAndFragment() {
        let signed = URL(string: "https://user:supersecret@media.example.org:8443/private/stream.m3u8?token=bearer123&sig=xyz#access_token=fragsecret")!
        let displayed = SafeURL.display(signed)
        #expect(displayed == "https://media.example.org")
        #expect(!displayed.contains("user"))
        #expect(!displayed.contains("supersecret"))
        #expect(!displayed.contains("8443"))
        #expect(!displayed.contains("private"))
        #expect(!displayed.contains("bearer123"))
        #expect(!displayed.contains("fragsecret"))

        #expect(SafeURL.display(URL(string: "file:///Users/alice/secret.mp4")!) == "Hidden address")
        #expect(SafeURL.display(URL(string: "data:text/plain;base64,SGVsbG8=")!) == "Hidden address")
        #expect(SafeURL.display(URL(string: "about:blank")!) == "Hidden address")
    }

    @Test func candidateQueueAndCommandDescriptionsNeverLeakSecrets() throws {
        let token = "tok_live_987654321"
        let pageSecret = "page_sess_abcdef"
        let fragmentSecret = "frag_secret_42"
        let titleSecret = "Confidential Meeting Recording"
        let mediaURL = URL(string: "https://stream.example.org/vault/master.m3u8?token=\(token)#\(fragmentSecret)")!
        let pageURL = URL(string: "https://app.example.org/private/room?session=\(pageSecret)")!

        let candidate = try MediaCandidate(
            url: mediaURL,
            pageURL: pageURL,
            title: titleSecret,
            source: "Private Tab",
            isPrivate: true
        )

        var queue = PlaybackQueue()
        let enqueued = queue.enqueue(candidate)
        #expect(enqueued)
        queue.setPhase(.playing)

        let commands: [ReceiverCommand] = [
            .load(mediaURL, title: titleSecret),
            .enqueue(mediaURL, title: titleSecret),
            .addView(mediaURL, title: titleSecret),
        ]

        let surfaces = [
            candidate.safeDescription,
            String(describing: candidate),
            String(reflecting: candidate),
            "\(candidate)",
            String(describing: queue),
            String(reflecting: queue),
            "\(queue)",
        ] + commands.flatMap { [String(describing: $0), String(reflecting: $0), "\($0)"] }

        for output in surfaces {
            #expect(!output.contains(token))
            #expect(!output.contains(pageSecret))
            #expect(!output.contains(fragmentSecret))
            #expect(!output.contains(titleSecret))
            #expect(!output.contains("app.example.org"))
            #expect(!output.contains("Private Tab"))
            #expect(!output.contains("/vault/"))
            #expect(!output.contains("/private/"))
            #expect(output.contains("https://stream.example.org"))
        }

        let credentialedCommand = ReceiverCommand.load(
            URL(string: "https://alice:hunter2@media.example.org/secret.m3u8?token=xyz")!,
            title: titleSecret
        )
        let fileCommand = ReceiverCommand.addView(URL(string: "file:///Users/alice/private.mp4")!, title: titleSecret)
        for output in [String(describing: credentialedCommand), String(reflecting: credentialedCommand)] {
            #expect(output == "load(https://media.example.org)")
            #expect(!output.contains("alice"))
            #expect(!output.contains("hunter2"))
            #expect(!output.contains("xyz"))
            #expect(!output.contains(titleSecret))
        }
        #expect(String(describing: fileCommand) == "addView(Hidden address)")
        #expect(String(reflecting: fileCommand) == "addView(Hidden address)")
    }

    @Test func mediaCandidateRejectsCredentialsUnsupportedSchemesAndOversizedInputs() throws {
        let validURL = URL(string: "https://example.org/video.mp4")!
        let validPage = Self.publicPage

        let badURLs = [
            "https://user:pass@example.org/video.mp4",
            "https://user@example.org/video.mp4",
            "file:///tmp/secret.mp4",
            "blob:https://example.org/1234",
            "data:video/mp4;base64,AAAA",
            "javascript:alert(1)",
            "ftp://example.org/video.mp4",
            "https://example.org/\(String(repeating: "a", count: 8200)).mp4",
        ]

        for raw in badURLs {
            let bad = URL(string: raw)!
            #expect(throws: MediaValidationError.unsupportedURL) {
                try MediaCandidate(url: bad, pageURL: validPage, title: "Test")
            }
            #expect(throws: MediaValidationError.unsupportedURL) {
                try MediaCandidate(url: validURL, pageURL: bad, title: "Test")
            }
        }

        #expect(throws: MediaValidationError.invalidMetadata) {
            try MediaCandidate(url: validURL, pageURL: validPage, title: String(repeating: "t", count: 2049))
        }
        #expect(throws: MediaValidationError.invalidMetadata) {
            try MediaCandidate(url: validURL, pageURL: validPage, title: "Valid", source: String(repeating: "s", count: 129))
        }
    }

    @Test func receiverCommandRejectsCredentialsAndUnsupportedSchemes() {
        let credentialURL = URL(string: "https://user:secret@example.org/live.m3u8")!
        let fileURL = URL(string: "file:///var/mobile/private.mp4")!
        let validURL = URL(string: "https://example.org/live.m3u8?token=abc")!
        let longTitle = String(repeating: "x", count: 2049)

        #expect(!ReceiverCommand.load(credentialURL, title: "Creds").isValid)
        #expect(!ReceiverCommand.enqueue(fileURL, title: "File").isValid)
        #expect(!ReceiverCommand.addView(validURL, title: longTitle).isValid)
        #expect(ReceiverCommand.load(validURL, title: "OK").isValid)
        #expect(!ReceiverCapabilities.appleTV.browserCredentials)
    }
}
