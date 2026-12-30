import Foundation
import Testing
@testable import CastCore

@Suite("LiveDVRWindow, WebVTTStyleParser, and SubtitleTimingAdjuster")
struct LiveDVRAndSubtitleTests {
    @Test("LiveDVRWindow parses sliding live HLS playlist with eviction and hold-back margins")
    func liveSlidingPlaylistDVRWindow() {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:1042
        #EXT-X-PROGRAM-DATE-TIME:2026-12-30T12:00:00.000Z
        #EXTINF:6.0,
        seg1042.ts
        #EXTINF:6.0,
        seg1043.ts
        #EXTINF:6.0,
        seg1044.ts
        #EXTINF:6.0,
        seg1045.ts
        #EXTINF:6.0,
        seg1046.ts
        #EXTINF:6.0,
        seg1047.ts
        """

        let window = LiveDVRWindow.parse(playlist: playlist)
        #expect(window != nil)
        guard let window else { return }

        #expect(window.playlistType == .live)
        #expect(window.isLive)
        #expect(!window.isEnded)
        #expect(!window.isLowLatency)
        #expect(window.mediaSequence == 1042)
        #expect(window.segmentCount == 6)
        #expect(window.targetDuration == 6)
        #expect(window.duration == 36)
        // Eviction margin = min(6, 36*0.25) = 6; hold-back = 3 * 6 = 18 -> safe range 6...18
        #expect(window.safeSeekStart == 6)
        #expect(window.safeLiveEdge == 18)
        #expect(window.clampSeek(0) == 6)
        #expect(window.clampSeek(100) == 18)
        #expect(window.clampSeek(12) == 12)
        #expect(window.clampSeek(.nan) == nil)
        #expect(window.isAtLiveEdge(position: 16, threshold: 4))
        #expect(!window.isAtLiveEdge(position: 6, threshold: 4))

        let wallClockNow = Date(timeIntervalSince1970: 1_798_632_040) // 12:00:40Z (40s after PDT)
        let latency = window.estimatedLiveLatency(at: 18, now: wallClockNow)
        #expect(latency != nil)
        #expect(abs((latency ?? 0) - 22.0) < 0.01)
    }

    @Test("LiveDVRWindow handles VOD, EVENT, and LL-HLS partial segments")
    func vodEventAndLowLatencyPlaylists() {
        let vod = """
        #EXTM3U
        #EXT-X-TARGETDURATION:10
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:10.0,
        a.ts
        #EXTINF:8.5,
        b.ts
        #EXT-X-ENDLIST
        """
        let vodWindow = LiveDVRWindow.parse(playlist: vod)
        #expect(vodWindow?.isLive == false)
        #expect(vodWindow?.isEnded == true)
        #expect(vodWindow?.evictionMargin == 0)
        #expect(vodWindow?.liveEdgeHoldBack == 0)
        #expect(vodWindow?.duration == 18.5)
        #expect(vodWindow?.estimatedLiveLatency(at: 5) == nil)

        let llhls = """
        #EXTM3U
        #EXT-X-TARGETDURATION:4
        #EXT-X-PART-INF:PART-TARGET=0.5
        #EXT-X-SERVER-CONTROL:PART-HOLD-BACK=1.5
        #EXTINF:4.0,
        seg1.m4s
        #EXT-X-PART:DURATION=0.5,URI="seg2.0.m4s"
        #EXT-X-PART:DURATION=0.5,URI="seg2.1.m4s"
        """
        let llWindow = LiveDVRWindow.parse(playlist: llhls)
        #expect(llWindow?.isLowLatency == true)
        #expect(llWindow?.partialSegmentCount == 2)
        #expect(llWindow?.duration == 5.0)
        #expect(llWindow?.liveEdgeHoldBack == 1.5)
        #expect(LiveDVRWindow.formatBehindLive(0.4) == "Live")
        #expect(LiveDVRWindow.formatBehindLive(12.2) == "-12s")
        #expect(LiveDVRWindow.formatBehindLive(125) == "-2:05")
    }

    @Test("WebVTTStyleParser parses cue settings, nested spans, strips XSS tags, and avoids double entity decode")
    func webVTTStyleParserSanitizationAndEntities() {
        let settings = WebVTTStyleParser.parseCueSettings("line:85%,end position:50% align:middle size:120% vertical:rl")
        #expect(settings.linePercent == 85)
        #expect(settings.positionPercent == 50)
        #expect(settings.sizePercent == 100) // clamped to 100%
        #expect(settings.alignment == .center)
        #expect(settings.vertical == .rl)

        let spans = WebVTTStyleParser.parseSpans(
            from: "<v.loud Alice><b>Hello</b> <i>&amp;lt;world&gt;</i><script>alert(1)</script><style>body{}</style><img src=x onerror=y> <u>now</u></v>"
        )
        #expect(spans.count == 5)
        #expect(spans[0] == SubtitleSpan(text: "Hello", style: [.bold], voice: "Alice", classes: ["loud"]))
        #expect(spans[1] == SubtitleSpan(text: " ", style: [], voice: "Alice", classes: ["loud"]))
        // `&amp;lt;` must decode strictly once to `&lt;` (never double-decoded to `<`).
        #expect(spans[2] == SubtitleSpan(text: "&lt;world>", style: [.italic], voice: "Alice", classes: ["loud"]))
        #expect(spans[3] == SubtitleSpan(text: " ", style: [], voice: "Alice", classes: ["loud"]))
        #expect(spans[4] == SubtitleSpan(text: "now", style: [.underline], voice: "Alice", classes: ["loud"]))

        let plain = WebVTTStyleParser.plainText(from: "A&nbsp;B&lrm;C&rlm;D")
        #expect(plain == "A\u{00A0}B\u{200E}C\u{200F}D")
    }

    @Test("SubtitleTimingAdjuster clamps offset, projects non-negative cues, and performs O(log N) lookup")
    func subtitleTimingAdjusterAndTimeline() {
        var adjuster = SubtitleTimingAdjuster(offsetSeconds: 0, stepSeconds: 0.25)
        #expect(adjuster.isZero)
        #expect(adjuster.formattedOffset == "0.00s")

        adjuster.step(by: 2)
        #expect(adjuster.offsetSeconds == 0.5)
        #expect(adjuster.formattedOffset == "+0.50s")

        adjuster.setOffset(42.0)
        #expect(adjuster.offsetSeconds == SubtitleTimingAdjuster.maxOffset)
        adjuster.setOffset(-99.0)
        #expect(adjuster.offsetSeconds == SubtitleTimingAdjuster.minOffset)

        // Negative shift clamps cue start to 0 and drops cues that end <= 0.
        adjuster.setOffset(-2.0)
        let cues = [
            SubtitleCue(startSeconds: 0.5, endSeconds: 1.5, text: "Dropped"),
            SubtitleCue(startSeconds: 1.0, endSeconds: 4.0, text: "Clamped"),
            SubtitleCue(startSeconds: 10.0, endSeconds: 12.0, text: "Later")
        ]
        let shifted = adjuster.shiftedCues(cues)
        #expect(shifted.count == 2)
        #expect(shifted[0] == SubtitleCue(startSeconds: 0, endSeconds: 2.0, text: "Clamped"))
        #expect(shifted[1] == SubtitleCue(startSeconds: 8.0, endSeconds: 10.0, text: "Later"))

        // O(log N) binary search across large timeline with overlapping cues.
        var manyCues: [SubtitleCue] = []
        for i in 0..<500 {
            let start = Double(i) * 3.0
            manyCues.append(SubtitleCue(startSeconds: start, endSeconds: start + 2.5, text: "Cue \(i)"))
        }
        let timeline = SubtitleTimeline(cues: manyCues)
        adjuster.setOffset(1.0) // delays cues by +1s: Cue 200 (600...602.5) is active at 601...603.5
        #expect(adjuster.activeCueText(at: 600.5, in: timeline) == nil)
        #expect(adjuster.activeCueText(at: 601.5, in: timeline) == "Cue 200")
        #expect(adjuster.activeCueText(at: 603.6, in: timeline) == nil)

        adjuster.reset()
        #expect(adjuster.isZero)
    }
}
