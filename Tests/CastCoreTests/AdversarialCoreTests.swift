import Foundation
import Testing
@testable import CastCore

@Test func safeURLRejectsAdversarialSchemesEmptyHostsAndOversizedURLs() throws {
    let rejected = [
        "file:///private/var/mobile/video.mp4",
        "javascript:alert(1)",
        "data:video/mp4;base64,AAAA",
        "blob:https://example.org/1234",
        "ftp://example.org/video.mp4",
        "rtsp://example.org/live",
        "/relative/path.m3u8",
        "https:///missing-host.mp4",
        "https://:8080/empty-host.mp4",
        "https://user@example.org/video.mp4",
        "https://:pass@example.org/video.mp4",
        "https://@example.org/video.mp4",
        "https://user:pass@example.org/video.mp4"
    ]
    for raw in rejected {
        let url = try #require(URL(string: raw))
        #expect(!SafeURL.isNetworkMedia(url), "Expected rejection for \(raw)")
    }

    #expect(SafeURL.isNetworkMedia(try #require(URL(string: "HTTP://example.org/a.mp4"))))
    #expect(SafeURL.isNetworkMedia(try #require(URL(string: "HtTpS://example.org/a.mp4"))))

    let prefix = "https://example.org/"
    let maxValid = try #require(URL(string: prefix + String(repeating: "a", count: 8192 - prefix.utf8.count)))
    let overLimit = try #require(URL(string: prefix + String(repeating: "a", count: 8193 - prefix.utf8.count)))
    #expect(SafeURL.isNetworkMedia(maxValid))
    #expect(!SafeURL.isNetworkMedia(overLimit))

    #expect(SafeURL.display(try #require(URL(string: "https://:8080/empty-host.mp4"))) == "Hidden address")
    #expect(SafeURL.display(try #require(URL(string: "/relative/path"))) == "Hidden address")
    #expect(SafeURL.display(try #require(URL(string: "https://[2001:db8::1]:8443/live.m3u8?token=secret"))) == "https://2001:db8::1")
}

@Test func hlsManifestHandlesAdversarialInputsAndAttributeBoundaries() throws {
    let base = try #require(URL(string: "https://example.org/master.m3u8"))

    let averageBandwidthFirst = """
    
      #EXTM3U\r
    #EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1500000,BANDWIDTH=3000000,RESOLUTION=1920x1080\r
    1080.m3u8\r
    """
    let parsed = HLSManifest.variants(in: averageBandwidthFirst, relativeTo: base)
    #expect(parsed.count == 1)
    #expect(parsed.first?.bandwidth == 3_000_000)
    #expect(parsed.first?.height == 1080)

    let adversarial = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=640x360
    file:///etc/passwd
    #EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=640x360
    javascript:alert(1)
    #EXT-X-STREAM-INF:BANDWIDTH=700000,RESOLUTION=640x360
    https://user:secret@example.org/private.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=854x480
    #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720
    # comment between stream-inf and URI

    video/720.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720
    https://example.org/video/720.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=notanumber,RESOLUTION=1920xbad
    video/malformed-attrs.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1920x1080
    """
    let variants = HLSManifest.variants(in: adversarial, relativeTo: base)
    #expect(variants.count == 2)
    #expect(variants[0].url.absoluteString == "https://example.org/video/720.m3u8")
    #expect(variants[0].bandwidth == 1_200_000)
    #expect(variants[0].height == 720)
    #expect(variants[1].url.absoluteString == "https://example.org/video/malformed-attrs.m3u8")
    #expect(variants[1].bandwidth == nil)
    #expect(variants[1].height == nil)

    let header = "#EXTM3U\n"
    let trailer = "#EXT-X-STREAM-INF:BANDWIDTH=100\na.m3u8"
    let padLength = 2_000_000 - header.utf8.count - trailer.utf8.count - 1
    let exactLimit = header + "#" + String(repeating: " ", count: padLength - 1) + "\n" + trailer
    let overLimit = header + "#" + String(repeating: " ", count: padLength) + "\n" + trailer
    #expect(exactLimit.utf8.count == 2_000_000)
    #expect(overLimit.utf8.count == 2_000_001)
    #expect(HLSManifest.variants(in: exactLimit, relativeTo: base).count == 1)
    #expect(HLSManifest.variants(in: overLimit, relativeTo: base).isEmpty)

    #expect(!HLSManifest.isLive("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\na.m3u8"))
    #expect(!HLSManifest.isLive("#EXTINF:2\na.ts"))
    #expect(HLSManifest.isLive("#EXTM3U\n#EXTINF:2\na.ts"))
    #expect(!HLSManifest.isLive("#EXTM3U\n#EXTINF:2\na.ts\n#EXT-X-ENDLIST"))
}

@Test func mediaCandidateValidatesPageURLUTF8LimitsAndHeightBounds() throws {
    let validURL = try #require(URL(string: "https://example.org/video.mp4"))
    let validPage = try #require(URL(string: "https://example.org/watch"))

    #expect(throws: MediaValidationError.unsupportedURL) {
        try MediaCandidate(url: validURL, pageURL: try #require(URL(string: "file:///local.html")), title: "Film")
    }
    #expect(throws: MediaValidationError.unsupportedURL) {
        try MediaCandidate(url: validURL, pageURL: try #require(URL(string: "https://user@example.org/watch")), title: "Film")
    }

    // 512 4-byte emoji = 2048 UTF-8 bytes (accepted); 513 = 2052 UTF-8 bytes (rejected).
    let maxTitle = String(repeating: "🎬", count: 512)
    let overTitle = String(repeating: "🎬", count: 513)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: maxTitle).title == maxTitle)
    #expect(throws: MediaValidationError.invalidMetadata) {
        try MediaCandidate(url: validURL, pageURL: validPage, title: overTitle)
    }

    let maxSource = String(repeating: "s", count: 128)
    let overSource = String(repeating: "s", count: 129)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "Film", source: maxSource).source == maxSource)
    #expect(throws: MediaValidationError.invalidMetadata) {
        try MediaCandidate(url: validURL, pageURL: validPage, title: "Film", source: overSource)
    }

    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "Zero", height: 0).height == nil)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "Negative", height: -10).height == nil)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "TooTall", height: 16_385).height == nil)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "Min", height: 1).height == 1)
    #expect(try MediaCandidate(url: validURL, pageURL: validPage, title: "Max", height: 16_384).height == 16_384)

    let hls = try MediaCandidate(url: try #require(URL(string: "https://example.org/MASTER.M3U8")), pageURL: validPage, title: "HLS")
    let dash = try MediaCandidate(url: try #require(URL(string: "https://example.org/stream.mpd")), pageURL: validPage, title: "DASH")
    let unknown = try MediaCandidate(url: try #require(URL(string: "https://example.org/stream")), pageURL: validPage, title: "Raw")
    #expect(hls.kind == .hls)
    #expect(hls.qualityLabel == "Adaptive HLS")
    #expect(dash.kind == .dash)
    #expect(dash.qualityLabel == "Dash")
    #expect(unknown.kind == .unknown)
    #expect(unknown.qualityLabel == "Unknown")
}

@Test func playbackQueueHandlesEmptyRemovePrivateAndClearBoundaries() throws {
    let page = try #require(URL(string: "https://example.org"))
    let publicA = try MediaCandidate(url: try #require(URL(string: "https://example.org/a.mp4")), pageURL: page, title: "A", isPrivate: false)
    let privateB = try MediaCandidate(url: try #require(URL(string: "https://example.org/b.mp4")), pageURL: page, title: "B", isPrivate: true)

    var queue = PlaybackQueue()
    queue.finishCurrent()
    #expect(queue.items.isEmpty)
    #expect(queue.phase == .idle)

    queue.enqueue(publicA)
    queue.enqueue(privateB)
    queue.setPhase(.playing)

    queue.remove(id: "https://example.org/nonexistent.mp4")
    #expect(queue.items.count == 2)
    #expect(queue.phase == .playing)

    queue.removePrivateItems()
    #expect(queue.items == [publicA])
    #expect(queue.phase == .playing)

    queue.remove(id: publicA.id)
    #expect(queue.items.isEmpty)
    #expect(queue.phase == .idle)

    queue.enqueue(privateB)
    queue.setPhase(.loading)
    queue.removePrivateItems()
    #expect(queue.items.isEmpty)
    #expect(queue.phase == .idle)

    queue.enqueue(publicA)
    queue.setPhase(.paused)
    queue.clear()
    #expect(queue.items.isEmpty)
    #expect(queue.phase == .idle)
}

@Test func receiverCommandRejectsMalformedPayloadsAndOutOfRangeValues() throws {
    #expect(ReceiverCommand.seek(0).isValid)
    #expect(ReceiverCommand.seek(31_536_000).isValid)
    #expect(!ReceiverCommand.seek(-0.001).isValid)
    #expect(!ReceiverCommand.seek(31_536_000.001).isValid)
    #expect(!ReceiverCommand.seek(.nan).isValid)
    #expect(!ReceiverCommand.seek(.infinity).isValid)
    #expect(!ReceiverCommand.seek(-.infinity).isValid)

    let badURL = try #require(URL(string: "https://:8080/bad.mp4"))
    let validURL = try #require(URL(string: "https://example.org/good.mp4"))
    let overTitle = String(repeating: "x", count: 2049)
    #expect(!ReceiverCommand.load(badURL, title: "Bad").isValid)
    #expect(!ReceiverCommand.enqueue(badURL, title: "Bad").isValid)
    #expect(!ReceiverCommand.addView(badURL, title: "Bad").isValid)
    #expect(!ReceiverCommand.load(validURL, title: overTitle).isValid)
    #expect(!ReceiverCommand.enqueue(validURL, title: overTitle).isValid)
    #expect(!ReceiverCommand.addView(validURL, title: overTitle).isValid)

    let controlCommands: [ReceiverCommand] = [.next, .retryCurrent, .removeCurrent, .play, .pause, .stop, .status]
    for command in controlCommands {
        #expect(command.isValid)
        let data = try JSONEncoder().encode(command)
        #expect(try JSONDecoder().decode(ReceiverCommand.self, from: data) == command)
    }

    let malformedJSONPayloads = [
        Data(),
        Data("{".utf8),
        Data("{\"unknownCommand\":{}}".utf8),
        Data("{\"seek\":{\"_0\":\"not-a-number\"}}".utf8)
    ]
    for payload in malformedJSONPayloads {
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(ReceiverCommand.self, from: payload)
        }
    }

    let adversarialLoadJSON = Data("{\"load\":{\"_0\":\"javascript:alert(1)\",\"title\":\"XSS\"}}".utf8)
    let decodedLoad = try JSONDecoder().decode(ReceiverCommand.self, from: adversarialLoadJSON)
    #expect(!decodedLoad.isValid)

    let adversarialSeekJSON = Data("{\"seek\":{\"_0\":-5}}".utf8)
    let decodedSeek = try JSONDecoder().decode(ReceiverCommand.self, from: adversarialSeekJSON)
    #expect(!decodedSeek.isValid)
}
