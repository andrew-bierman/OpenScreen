import Foundation
import Testing
@testable import CastCore

@Test func exactSignedIdentityAndValidation() throws {
    let a = try MediaCandidate(url: URL(string: "https://example.org/watch.m3u8?token=a")!, pageURL: URL(string: "https://example.org")!, title: "Film")
    let b = try MediaCandidate(url: URL(string: "https://example.org/watch.m3u8?token=b")!, pageURL: a.pageURL, title: "Film")
    #expect(a.id != b.id)
    #expect(a.kind == .hls)
    #expect(!a.safeDescription.contains("token"))
    #expect(throws: MediaValidationError.self) { try MediaCandidate(url: URL(string: "blob:https://example.org/a")!, pageURL: a.pageURL, title: "Blob") }
    #expect(throws: MediaValidationError.self) { try MediaCandidate(url: URL(string: "https://user:password@example.org/a.mp4")!, pageURL: a.pageURL, title: "Credentials") }
}

@Test func queueFailureAndEndAreDifferent() throws {
    let a = try MediaCandidate(url: URL(string: "https://example.org/a.mp4")!, pageURL: URL(string: "https://example.org")!, title: "A")
    let b = try MediaCandidate(url: URL(string: "https://example.org/b.mp4")!, pageURL: a.pageURL, title: "B")
    var queue = PlaybackQueue()
    let insertedA = queue.enqueue(a)
    let duplicateA = queue.enqueue(a)
    let insertedB = queue.enqueue(b)
    #expect(insertedA)
    #expect(!duplicateA)
    #expect(insertedB)
    queue.fail("Expired. Rediscover the source.")
    #expect(queue.current == a)
    #expect(queue.items.count == 2)
    queue.disconnect()
    #expect(queue.current == a)
    queue.finishCurrent()
    #expect(queue.current == b)
    queue.finishCurrent()
    #expect(queue.current == nil)
}

@Test func hlsVariantsResolveRelativeURLs() throws {
    let text = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720,CODECS="avc1.4d401f,mp4a.40.2"
    video/720.m3u8?token=x
    #EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080
    https://cdn.example.org/1080.m3u8
    """
    let variants = HLSManifest.variants(in: text, relativeTo: URL(string: "https://example.org/master.m3u8")!)
    #expect(variants.count == 2)
    #expect(variants.first?.height == 720)
    #expect(variants.first?.url.absoluteString == "https://example.org/video/720.m3u8?token=x")
    #expect(HLSManifest.isLive("#EXTM3U\n#EXTINF:2\na.ts"))
    #expect(!HLSManifest.isLive("#EXTM3U\n#EXT-X-ENDLIST"))
    #expect(HLSManifest.variants(in: "not a playlist", relativeTo: URL(string: "https://example.org")!).isEmpty)
}

@Test func receiverPolicyAndRedaction() throws {
    #expect(SafeURL.display(URL(string: "https://name:secret@example.org/path?token=secret#fragment")!) == "https://example.org")
    #expect(ReceiverCapabilities.appleTV.supports(.hls))
    #expect(!ReceiverCapabilities.appleTV.supports(.dash))
    #expect(ReceiverCommand.seek(4).isValid)
    #expect(!ReceiverCommand.seek(.infinity).isValid)
    #expect(!ReceiverCommand.seek(-1).isValid)
}

@Test func mediaCandidateKindInferenceHeightClampingAndLabels() throws {
    let page = URL(string: "https://example.org")!
    let mp4 = try MediaCandidate(url: URL(string: "https://example.org/video.M4V")!, pageURL: page, title: "Clip", height: 1080)
    #expect(mp4.kind == .progressive)
    #expect(mp4.height == 1080)
    #expect(mp4.qualityLabel == "1080p")

    let dash = try MediaCandidate(url: URL(string: "https://example.org/manifest.mpd")!, pageURL: page, title: "Dash", height: 0)
    #expect(dash.kind == .dash)
    #expect(dash.height == nil)
    #expect(dash.qualityLabel == "Dash")

    let oversizedHeight = try MediaCandidate(url: URL(string: "https://example.org/stream.m3u8?sig=secret")!, pageURL: page, title: "HLS", height: 16385, isPrivate: true)
    #expect(oversizedHeight.kind == .hls)
    #expect(oversizedHeight.height == nil)
    #expect(oversizedHeight.qualityLabel == "Adaptive HLS")
    #expect(!oversizedHeight.description.contains("secret"))
    #expect(oversizedHeight.debugDescription == oversizedHeight.description)

    let unknown = try MediaCandidate(url: URL(string: "https://example.org/feed.bin")!, pageURL: page, title: "Bin")
    #expect(unknown.kind == .unknown)
    #expect(unknown.qualityLabel == "Unknown")

    let progressiveNoHeight = try MediaCandidate(url: URL(string: "https://example.org/clip.MOV")!, pageURL: page, title: "Movie")
    #expect(progressiveNoHeight.kind == .progressive)
    #expect(progressiveNoHeight.qualityLabel == "Progressive")

    let upperHLS = try MediaCandidate(url: URL(string: "https://example.org/MASTER.M3U8?sig=1")!, pageURL: page, title: "Upper HLS")
    #expect(upperHLS.kind == .hls)
    #expect(upperHLS.qualityLabel == "Adaptive HLS")

    // Default MediaCandidateFilter fast path preserves order and bitmask availableFilters short-circuits cleanly.
    let list = [mp4, dash, upperHLS, unknown]
    #expect(MediaCandidateFilter.apply(to: list) == list)
    #expect(MediaCandidateFilter.availableFilters(for: list) == [.all, .hls, .progressive, .dash])
}

@Test func mediaCandidateMetadataAndPageURLValidation() throws {
    let page = URL(string: "https://example.org")!
    let media = URL(string: "https://example.org/video.mp4")!

    #expect(throws: MediaValidationError.unsupportedURL) {
        try MediaCandidate(url: media, pageURL: URL(string: "file:///tmp/page.html")!, title: "Bad page")
    }
    #expect(throws: MediaValidationError.invalidMetadata) {
        try MediaCandidate(url: media, pageURL: page, title: String(repeating: "a", count: 2049))
    }
    #expect(throws: MediaValidationError.invalidMetadata) {
        try MediaCandidate(url: media, pageURL: page, title: "OK", source: String(repeating: "s", count: 129))
    }
}
