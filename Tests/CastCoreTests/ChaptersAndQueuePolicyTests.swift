import Foundation
import Testing
@testable import CastCore

@Suite("ChapterMarkerParser, QueuePersistencePolicy, and PiPTransitionState")
struct ChaptersAndQueuePolicyTests {
    // MARK: - ChapterMarkerParser

    @Test("WebVTT chapters parse BOM, ignore NOTE/STYLE, trim overlaps, and clamp to totalDuration")
    func webVTTChapterParsingAndNormalization() {
        let vtt = """
        \u{FEFF}WEBVTT

        NOTE Ignore this chapter comment

        STYLE
        ::cue { color: white; }

        chapter-2
        00:01:00.000 --> 00:02:30.000 align:start
        <b>Part Two &amp; Beyond</b>

        00:00:00.000 --> 00:01:15.000
        Intro &lt;Opening&gt;

        02:20.000 --> 05:00.000
        Finale
        """

        let chapters = ChapterMarkerParser.parseWebVTT(vtt, totalDuration: 200)
        #expect(chapters.count == 3)
        #expect(chapters[0].index == 0)
        #expect(chapters[0].title == "Intro <Opening>")
        #expect(chapters[0].startSeconds == 0)
        #expect(chapters[0].endSeconds == 60)

        #expect(chapters[1].index == 1)
        #expect(chapters[1].title == "Part Two & Beyond")
        #expect(chapters[1].startSeconds == 60)
        #expect(chapters[1].endSeconds == 140)

        #expect(chapters[2].index == 2)
        #expect(chapters[2].title == "Finale")
        #expect(chapters[2].startSeconds == 140)
        #expect(chapters[2].endSeconds == 200)
    }

    @Test("HLS EXT-X-DATERANGE parses anchored chapters and skips non-chapter ad markers")
    func hlsDaterangeChapterParsing() {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00Z
        #EXT-X-DATERANGE:ID="ad-1",CLASS="com.apple.hls.interstitial",START-DATE="2026-01-01T00:00:10Z",DURATION=15.0
        #EXT-X-DATERANGE:ID="ch-1",CLASS="com.apple.hls.chapter",START-DATE="2026-01-01T00:00:00Z",DURATION=90.0,X-CHAPTER-TITLE="Cold Open"
        #EXT-X-DATERANGE:ID="ch-2",CLASS="com.apple.hls.chapter",START-DATE="2026-01-01T00:01:30Z",END-DATE="2026-01-01T00:04:00Z",X-CHAPTER-TITLE="Main Theme"
        #EXT-X-DATERANGE:ID="ch-3",START-DATE="2026-01-01T00:04:00Z",X-TITLE="Credits"
        """

        let chapters = ChapterMarkerParser.parse(playlist, totalDuration: 300)
        #expect(chapters.count == 3)
        #expect(chapters[0].title == "Cold Open")
        #expect(chapters[0].startSeconds == 0)
        #expect(chapters[0].endSeconds == 90)
        #expect(chapters[1].title == "Main Theme")
        #expect(chapters[1].startSeconds == 90)
        #expect(chapters[1].endSeconds == 240)
        #expect(chapters[2].title == "Credits")
        #expect(chapters[2].startSeconds == 240)
        #expect(chapters[2].endSeconds == 300)
    }

    @Test("O(log N) chapter navigation handles active, next, previous rewindThreshold, and gaps")
    func chapterBinarySearchNavigation() {
        var chapters: [MediaChapter] = []
        for idx in 0..<250 {
            let start = Double(idx * 20)
            chapters.append(
                MediaChapter(index: idx, title: "Chapter \(idx + 1)", startSeconds: start, endSeconds: start + 18)
            )
        }

        let active = ChapterMarkerParser.activeChapter(at: 2005, in: chapters)
        #expect(active?.index == 100)
        #expect(active?.title == "Chapter 101")

        // Gap between 2018 and 2020 has no active chapter.
        #expect(ChapterMarkerParser.activeChapter(at: 2019, in: chapters) == nil)
        #expect(ChapterMarkerParser.nextChapter(after: 2019, in: chapters)?.index == 101)
        #expect(ChapterMarkerParser.previousChapter(before: 2019, in: chapters)?.index == 100)

        // Within rewindThreshold (<= 3s into chapter 100) jumps to chapter 99.
        #expect(ChapterMarkerParser.previousChapter(before: 2002.5, in: chapters, rewindThreshold: 3.0)?.index == 99)
        // Beyond rewindThreshold (> 3s into chapter 100) rewinds to chapter 100 start.
        #expect(ChapterMarkerParser.previousChapter(before: 2005.0, in: chapters, rewindThreshold: 3.0)?.index == 100)
        // Past final chapter has no next chapter.
        #expect(ChapterMarkerParser.nextChapter(after: 4999, in: chapters) == nil)
    }

    // MARK: - QueuePersistencePolicy

    @Test("QueuePersistencePolicy excludes private items and expired signed URLs while preserving public items")
    func queuePersistenceExcludesPrivateAndExpired() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let page = URL(string: "https://example.org/watch")!

        let publicFresh = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/fresh.m3u8?exp=1800003600&token=secret123")!,
            pageURL: page,
            title: "Fresh Stream",
            height: 1080
        )
        let privateItem = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/private.mp4")!,
            pageURL: page,
            title: "Private Video",
            isPrivate: true
        )
        let expiredItem = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/expired.mp4?exp=1799999000")!,
            pageURL: page,
            title: "Expired Video"
        )

        var queue = PlaybackQueue()
        let enqueued1 = queue.enqueue(publicFresh)
        let enqueued2 = queue.enqueue(privateItem)
        let enqueued3 = queue.enqueue(expiredItem)
        #expect(enqueued1 && enqueued2 && enqueued3)

        let policy = QueuePersistencePolicy()
        let snap = policy.snapshot(from: queue, now: now)
        #expect(snap.items.count == 1)
        #expect(snap.items[0].title == "Fresh Stream")
        #expect(!snap.items[0].description.contains("secret123"))

        let encoded = try #require(policy.encode(queue: queue, now: now))
        let restoredNow = policy.decode(encoded, now: now)
        #expect(restoredNow.items.count == 1)
        #expect(restoredNow.items[0].title == "Fresh Stream")
        #expect(!restoredNow.items[0].isPrivate)
        #expect(restoredNow.droppedExpiredCount == 0)

        // Two hours later, the signed URL has expired and is dropped on restore.
        let later = now.addingTimeInterval(7200)
        let restoredLater = policy.decode(encoded, now: later)
        #expect(restoredLater.items.isEmpty)
        #expect(restoredLater.droppedExpiredCount == 1)
    }

    @Test("QueuePersistencePolicy enforces item and byte budgets and recovers from corrupt/unknown schemas")
    func queuePersistenceBudgetsAndRecovery() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let page = URL(string: "https://example.org")!
        var queue = PlaybackQueue()
        for idx in 0..<20 {
            let candidate = try MediaCandidate(
                url: URL(string: "https://cdn.example.org/video-\(idx).mp4")!,
                pageURL: page,
                title: "Video \(idx) " + String(repeating: "x", count: 80)
            )
            let ok = queue.enqueue(candidate)
            #expect(ok)
        }

        let boundedPolicy = QueuePersistencePolicy(maxItems: 10, maxEncodedBytes: 900)
        let data = try #require(boundedPolicy.encode(queue: queue, now: now))
        #expect(data.count <= 900)
        let restored = boundedPolicy.decode(data, now: now)
        #expect(!restored.items.isEmpty)
        #expect(restored.items.count < 10)

        // Mixed valid + corrupted item + unknown future schemaVersion 99:
        let mixedJSON = """
        {
          "schemaVersion": 99,
          "savedAt": "2027-01-15T08:00:00Z",
          "items": [
            {
              "url": "https://cdn.example.org/good.mp4",
              "pageURL": "https://example.org",
              "title": "Good Item",
              "kind": "progressive",
              "source": "Page video",
              "discoveredAt": "2027-01-15T08:00:00Z"
            },
            {
              "url": "javascript:alert(1)",
              "pageURL": "https://example.org",
              "title": "Unsafe Scheme",
              "kind": "progressive",
              "source": "Page video",
              "discoveredAt": "2027-01-15T08:00:00Z"
            },
            {
              "broken": true
            }
          ]
        }
        """
        let recoveryPolicy = QueuePersistencePolicy(maxItemAge: nil)
        let recovered = recoveryPolicy.decode(Data(mixedJSON.utf8), now: now)
        #expect(recovered.recoveredFromUnknownSchema)
        #expect(recovered.items.count == 1)
        #expect(recovered.items[0].title == "Good Item")
        #expect(recovered.droppedCorruptCount == 2)

        // Completely malformed payload degrades safely without crashing.
        let garbage = recoveryPolicy.decode(Data("{not valid json".utf8), now: now)
        #expect(garbage.items.isEmpty)
        #expect(garbage.droppedCorruptCount == 1)
    }

    // MARK: - PiPTransitionState

    @Test("PiPTransitionState enforces privacy, TV handoff audio pause, and foreground restore resume")
    func pipTransitionStateMachine() {
        var state = PiPTransitionState()

        // Guard rails: private or casting sessions cannot enter PiP.
        let privateEffects = state.transition(.requestStart(isPrivate: true, isCastingToReceiver: false, wasPlaying: true))
        #expect(privateEffects.isEmpty)
        #expect(state.phase == .inactive)

        let castEffects = state.transition(.requestStart(isPrivate: false, isCastingToReceiver: true, wasPlaying: true))
        #expect(castEffects.isEmpty)
        #expect(state.phase == .inactive)

        // Normal start -> active -> restore preserves wasPlaying resume intent.
        let startEffects = state.transition(.requestStart(isPrivate: false, isCastingToReceiver: false, wasPlaying: true))
        #expect(startEffects == [.startSystemPiP])
        #expect(state.phase == .starting)

        let started = state.transition(.didStart)
        #expect(started.isEmpty)
        #expect(state.phase == .active)
        #expect(state.isPiPVisible)

        let restoring = state.transition(.requestRestoreToForeground)
        #expect(restoring == [.restoreForegroundUI])
        #expect(state.phase == .restoring)

        let restored = state.transition(.didRestoreToForeground)
        #expect(restored == [.resumeLocalPlayback])
        #expect(state.phase == .inactive)

        // TV cast handoff during active PiP immediately pauses local audio + stops PiP (no double audio).
        _ = state.transition(.requestStart(isPrivate: false, isCastingToReceiver: false, wasPlaying: true))
        _ = state.transition(.didStart)
        let handoffEffects = state.transition(.beginReceiverHandoff)
        #expect(handoffEffects == [.pauseLocalAudio, .stopSystemPiP])
        #expect(state.phase == .handingOffToReceiver)
        #expect(state.isLocalAudioPausedForHandoff)
        #expect(!state.shouldResumeOnRestore)

        let handoffDone = state.transition(.completeReceiverHandoff)
        #expect(handoffDone.isEmpty)
        #expect(state.phase == .inactive)

        // Entering private cover auto-dismisses active PiP and clears resume state.
        _ = state.transition(.requestStart(isPrivate: false, isCastingToReceiver: false, wasPlaying: true))
        _ = state.transition(.didStart)
        let coverEffects = state.transition(.enterPrivateCover)
        #expect(coverEffects == [.pauseLocalAudio, .stopSystemPiP])
        #expect(state.phase == .inactive)
        #expect(!state.shouldResumeOnRestore)
    }
}
