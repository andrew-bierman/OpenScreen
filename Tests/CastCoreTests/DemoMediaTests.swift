import Foundation
import Testing
@testable import CastCore

@Suite("DemoMedia")
struct DemoMediaTests {
    @Test func everyClipIsAValidDistinctSourceForTheQueueAndTheTV() throws {
        var queue = PlaybackQueue()
        for clip in DemoMedia.Clip.allCases {
            let candidate = try clip.candidate()
            #expect(candidate.kind == .progressive)
            #expect(!candidate.isPrivate)
            let added = queue.enqueue(candidate)
            #expect(added)
            #expect(ReceiverCommand.load(clip.url, title: clip.title).isValid)
            #expect(ReceiverCommand.addView(clip.url, title: clip.title).isValid)
            #expect(DemoMedia.clip(for: clip.url) == clip)
        }
        #expect(Set(DemoMedia.Clip.allCases.map(\.title)).count == DemoMedia.Clip.allCases.count)
    }

    @Test(arguments: [
        "https://example.org/demo-aurora.mp4",
        "http://openscreen-demo.example/demo-aurora.mp4",
        "https://openscreen-demo.example/other.mp4",
        "https://openscreen-demo.example/demo-aurora.mp4?token=1",
    ])
    func otherURLsAreUnchanged(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(DemoMedia.clip(for: url) == nil)
        #expect(DemoMedia.playbackURL(for: url) == url)
    }

    @Test func aMissingFileLeavesTheSourceUnchanged() {
        // The test runner does not contain the clips.
        let url = DemoMedia.Clip.aurora.url
        #expect(DemoMedia.playbackURL(for: url) == url)
    }
}
