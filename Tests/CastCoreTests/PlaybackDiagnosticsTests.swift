import Foundation
import Testing
@testable import CastCore

@Suite("PlaybackDiagnostics and ABRHealthAnalyzer")
struct PlaybackDiagnosticsTests {
    private func makeVariants() -> [HLSVariant] {
        [
            HLSVariant(url: URL(string: "https://cdn.example.com/live/1080p.m3u8")!, height: 1080, bandwidth: 6_000_000),
            HLSVariant(url: URL(string: "https://cdn.example.com/live/720p.m3u8")!, height: 720, bandwidth: 3_000_000),
            HLSVariant(url: URL(string: "https://cdn.example.com/live/480p.m3u8")!, height: 480, bandwidth: 1_200_000),
            HLSVariant(url: URL(string: "https://cdn.example.com/live/360p.m3u8")!, height: 360, bandwidth: 600_000)
        ]
    }

    @Test("RedactedURL strips credentials, query params, fragments, and signed paths")
    func redactedURLScrubsSensitiveParts() {
        let sensitive = URL(string: "https://alice:s3cr3t@cdn.example.com:8443/signed/token-abc123/master.m3u8?auth=xyz&exp=999#section")!
        let redacted = RedactedURL.redact(sensitive, isPrivate: false)

        #expect(redacted.value == "https://cdn.example.com:8443/<redacted>.m3u8")
        #expect(!redacted.isPrivate)
        #expect(RedactedURL.isSafeForExport(redacted.value))
        #expect(!redacted.value.contains("alice"))
        #expect(!redacted.value.contains("s3cr3t"))
        #expect(!redacted.value.contains("auth"))
        #expect(!redacted.value.contains("token-abc123"))
        #expect(!redacted.value.contains("section"))
    }

    @Test("RedactedURL omits default ports and hides private sessions unconditionally")
    func redactedURLPrivateAndDefaultPort() {
        let httpsURL = URL(string: "https://video.example.com:443/watch/secret-id?sig=1")!
        #expect(RedactedURL.redact(httpsURL, isPrivate: false).value == "https://video.example.com/<redacted>")

        let privateRedacted = RedactedURL.redact(httpsURL, isPrivate: true)
        #expect(privateRedacted.value == RedactedURL.privatePlaceholder)
        #expect(privateRedacted.isPrivate)
        #expect(!privateRedacted.value.contains("example.com"))

        #expect(RedactedURL.redact(nil, isPrivate: false).value == RedactedURL.unknownPlaceholder)
    }

    @Test("PlaybackDiagnosticsLog ring buffer maintains O(1) overwrite and chronological order")
    func ringBufferOverwriteAndOrder() {
        var log = PlaybackDiagnosticsLog(capacity: 3)
        let source = RedactedURL.redact(URL(string: "https://cdn.example.com/stream.m3u8")!)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 1...5 {
            log.record(
                kind: .seekLatency(milliseconds: Double(i * 100)),
                source: source,
                at: base.addingTimeInterval(Double(i))
            )
        }

        #expect(log.count == 3)
        #expect(log.droppedCount == 2)
        let latencies = log.events.compactMap { event -> Double? in
            if case .seekLatency(let ms) = event.kind { return ms }
            return nil
        }
        #expect(latencies == [300, 400, 500])

        log.clear()
        #expect(log.isEmpty)
        #expect(log.count == 0)
        #expect(log.droppedCount == 0)
        #expect(log.events.isEmpty)
    }

    @Test("Deterministic JSON and Markdown export never leaks private URLs or query strings")
    func deterministicExportsAreSafe() {
        var log = PlaybackDiagnosticsLog(capacity: 8)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let publicSource = RedactedURL.redact(URL(string: "https://cdn.example.com/secret/stream.m3u8?token=abc")!, isPrivate: false)
        let privateSource = RedactedURL.redact(URL(string: "https://private.example.org/video.mp4?k=1")!, isPrivate: true)

        log.record(kind: .startupLatency(milliseconds: 420), source: publicSource, at: base)
        log.record(kind: .httpRecovery(attempt: 1, succeeded: true), source: privateSource, at: base.addingTimeInterval(5))

        let report = ABRHealthAnalyzer.analyze(
            events: log.events,
            sessionDurationSeconds: 60,
            availableVariants: makeVariants(),
            now: base.addingTimeInterval(60)
        )

        let json1 = log.exportJSON(healthReport: report)
        let json2 = log.exportJSON(healthReport: report)
        #expect(json1 == json2)
        #expect(!json1.contains("token=abc"))
        #expect(!json1.contains("private.example.org"))
        #expect(json1.contains("<private-session>"))

        let md1 = log.exportMarkdown(healthReport: report)
        let md2 = log.exportMarkdown(healthReport: report)
        #expect(md1 == md2)
        #expect(md1.contains("Health Status: Healthy"))
        #expect(md1.contains("Startup Latency: 420 ms"))
        #expect(md1.contains("<private-session>"))
        #expect(!md1.contains("token=abc"))
    }

    @Test("ABRHealthAnalyzer classifies healthy, degraded, and unstable rebuffer sessions")
    func rebufferHealthClassification() {
        let source = RedactedURL.redact(URL(string: "https://cdn.example.com/live.m3u8")!)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let variants = makeVariants()

        let healthyEvents = [
            PlaybackDiagnosticEvent(id: 1, timestamp: base, source: source, kind: .startupLatency(milliseconds: 650)),
            PlaybackDiagnosticEvent(id: 2, timestamp: base.addingTimeInterval(10), source: source, kind: .seekLatency(milliseconds: 180))
        ]
        let healthy = ABRHealthAnalyzer.analyze(
            events: healthyEvents,
            sessionDurationSeconds: 120,
            availableVariants: variants,
            now: base.addingTimeInterval(120)
        )
        #expect(healthy.status == .healthy)
        #expect(healthy.rebufferRatio == 0)
        #expect(healthy.recommendation == nil)
        #expect(healthy.averageSeekLatencyMs == 180)

        let unstableEvents = [
            PlaybackDiagnosticEvent(id: 1, timestamp: base, source: source, kind: .stallStart),
            PlaybackDiagnosticEvent(id: 2, timestamp: base.addingTimeInterval(8), source: source, kind: .stallEnd(durationMilliseconds: 8_000)),
            PlaybackDiagnosticEvent(id: 3, timestamp: base.addingTimeInterval(20), source: source, kind: .stallStart),
            PlaybackDiagnosticEvent(id: 4, timestamp: base.addingTimeInterval(27), source: source, kind: .stallEnd(durationMilliseconds: 7_000))
        ]
        let unstable = ABRHealthAnalyzer.analyze(
            events: unstableEvents,
            sessionDurationSeconds: 100,
            availableVariants: variants,
            currentPreference: .auto,
            now: base.addingTimeInterval(100)
        )
        #expect(unstable.status == .unstable)
        #expect(unstable.stallCount == 2)
        #expect(unstable.totalStallDurationMs == 15_000)
        #expect(abs(unstable.rebufferRatio - 0.15) < 0.0001)
        #expect(abs(unstable.stallFrequencyPerMinute - 1.2) < 0.0001)
        // Unstable steps down 2 rungs from 1080p -> 480p.
        #expect(unstable.recommendation?.suggestedPreference == .maxHeight(480))
        #expect(unstable.recommendation?.targetVariant.height == 480)
    }

    @Test("ABRHealthAnalyzer detects oscillation within sliding window and clamps recommendation to available rungs")
    func oscillationDetectionAndClamping() {
        let source = RedactedURL.redact(URL(string: "https://cdn.example.com/live.m3u8")!)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let variants = makeVariants()

        let thrashEvents = [
            PlaybackDiagnosticEvent(id: 1, timestamp: base.addingTimeInterval(5), source: source, kind: .variantSwitch(fromHeight: 1080, toHeight: 720, bandwidth: 3_000_000)),
            PlaybackDiagnosticEvent(id: 2, timestamp: base.addingTimeInterval(18), source: source, kind: .variantSwitch(fromHeight: 720, toHeight: 1080, bandwidth: 6_000_000)),
            PlaybackDiagnosticEvent(id: 3, timestamp: base.addingTimeInterval(35), source: source, kind: .variantSwitch(fromHeight: 1080, toHeight: 720, bandwidth: 3_000_000))
        ]

        let degraded = ABRHealthAnalyzer.analyze(
            events: thrashEvents,
            sessionDurationSeconds: 60,
            availableVariants: variants,
            currentPreference: .auto,
            now: base.addingTimeInterval(50)
        )
        #expect(degraded.isOscillating)
        #expect(degraded.recentOscillationSwitches == 3)
        #expect(degraded.status == .degraded)
        // Degraded steps down 1 rung from 1080p -> 720p.
        #expect(degraded.recommendation?.suggestedPreference == .maxHeight(720))

        // Already at the lowest rung (360p) must NOT recommend a non-existent rung.
        let atLowest = ABRHealthAnalyzer.analyze(
            events: thrashEvents,
            sessionDurationSeconds: 60,
            availableVariants: variants,
            currentPreference: .maxHeight(360),
            now: base.addingTimeInterval(50)
        )
        #expect(atLowest.recommendation == nil)

        // Switches outside the sliding window are no longer oscillating.
        let cooledOff = ABRHealthAnalyzer.analyze(
            events: thrashEvents,
            sessionDurationSeconds: 300,
            availableVariants: variants,
            now: base.addingTimeInterval(250)
        )
        #expect(!cooledOff.isOscillating)
        #expect(cooledOff.status == .healthy)
    }
}
