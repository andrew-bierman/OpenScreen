import Foundation
import Testing
@testable import CastCore

@Test func hlsQualityOrderingFilteringAndSelection() throws {
    let v1080 = HLSVariant(url: URL(string: "https://cdn.example.org/1080.m3u8?token=secret1080")!, height: 1080, bandwidth: 5_000_000)
    let v720High = HLSVariant(url: URL(string: "https://cdn.example.org/720-high.m3u8?token=secret720h")!, height: 720, bandwidth: 2_800_000)
    let v720Low = HLSVariant(url: URL(string: "https://cdn.example.org/720-low.m3u8?token=secret720l")!, height: 720, bandwidth: 1_500_000)
    let v360 = HLSVariant(url: URL(string: "https://cdn.example.org/360.m3u8?token=secret360")!, height: 360, bandwidth: 800_000)
    let unsafe = HLSVariant(url: URL(string: "https://user:pass@cdn.example.org/bad.m3u8")!, height: 2160, bandwidth: 15_000_000)
    let blob = HLSVariant(url: URL(string: "blob:https://cdn.example.org/blob")!, height: 2160, bandwidth: 15_000_000)

    let ordered = PlaybackQualityPolicy.orderedVariants([v360, unsafe, v720Low, v1080, v720High, v1080, blob])
    #expect(ordered == [v1080, v720High, v720Low, v360])

    let highest = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .highest)
    #expect(highest?.variant == v1080)
    #expect(highest?.isFallback == false)
    #expect(highest?.label == "1080p")
    #expect(highest?.safeSourceDescription == "https://cdn.example.org")
    #expect(highest?.safeSourceDescription.contains("secret1080") == false)

    let auto = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .auto)
    #expect(auto?.variant == v1080)
    #expect(auto?.isFallback == false)

    let capped720 = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxHeight(720))
    #expect(capped720?.variant == v720High)
    #expect(capped720?.isFallback == false)

    let capped240 = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxHeight(240))
    #expect(capped240?.variant == v360)
    #expect(capped240?.isFallback == true)

    let cappedBandwidth = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxBandwidth(2_000_000))
    #expect(cappedBandwidth?.variant == v720Low)
    #expect(cappedBandwidth?.isFallback == false)

    let tooLowBandwidth = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxBandwidth(100_000))
    #expect(tooLowBandwidth?.variant == v360)
    #expect(tooLowBandwidth?.isFallback == true)

    #expect(PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxHeight(0)) == nil)
    #expect(PlaybackQualityPolicy.selectVariant(from: ordered, preference: .maxBandwidth(-10)) == nil)

    let exact = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .exact(variantID: v720Low.id))
    #expect(exact?.variant == v720Low)
    #expect(exact?.isFallback == false)

    let missingExact = PlaybackQualityPolicy.selectVariant(from: ordered, preference: .exact(variantID: "https://cdn.example.org/missing.m3u8"))
    #expect(missingExact?.variant == v1080)
    #expect(missingExact?.isFallback == true)

    let audioOnly = HLSVariant(url: URL(string: "https://cdn.example.org/audio.m3u8")!, height: nil, bandwidth: 128_000)
    #expect(PlaybackQualityPolicy.selectVariant(from: [audioOnly], preference: .auto)?.label == "128 kbps")

    // Ensure maxHeight fallback prefers the lowest video variant over an audio-only (height == nil) variant
    let mixedWithAudio = ordered + [audioOnly]
    let maxHeightFallbackWithAudio = PlaybackQualityPolicy.selectVariant(from: mixedWithAudio, preference: .maxHeight(240))
    #expect(maxHeightFallbackWithAudio?.variant == v360)
    #expect(maxHeightFallbackWithAudio?.isFallback == true)

    // Ensure maxBandwidth fallback prefers the lowest known-bandwidth variant over an unknown-bandwidth variant
    let noBandwidth = HLSVariant(url: URL(string: "https://cdn.example.org/nobw.m3u8")!, height: 144, bandwidth: nil)
    let maxBandwidthFallback = PlaybackQualityPolicy.selectVariant(from: ordered + [noBandwidth], preference: .maxBandwidth(100_000))
    #expect(maxBandwidthFallback?.variant == v360)
    #expect(maxBandwidthFallback?.isFallback == true)

    let unknown = HLSVariant(url: URL(string: "https://cdn.example.org/unknown.m3u8")!, height: nil, bandwidth: nil)
    #expect(PlaybackQualityPolicy.selectVariant(from: [unknown], preference: .auto)?.label == "Adaptive HLS")
    #expect(PlaybackQualityPolicy.selectVariant(from: [], preference: .auto) == nil)
}

@Test func liveSeekWindowClampingAndEdgeDetection() {
    #expect(LiveSeekWindow(start: -1, end: 100) == nil)
    #expect(LiveSeekWindow(start: 100, end: 50) == nil)
    #expect(LiveSeekWindow(start: 0, end: .infinity) == nil)
    #expect(LiveSeekWindow(start: 0, end: 100, liveEdgeTolerance: .nan) == nil)
    #expect(LiveSeekWindow(start: 0, end: 100, liveEdgeTolerance: -5) == nil)

    let noDVR = LiveSeekWindow(start: 500, end: 500)!
    #expect(noDVR.supportsDVR == false)
    #expect(noDVR.clamp(450) == 500)
    #expect(noDVR.clamp(550) == 500)
    #expect(noDVR.isAtLiveEdge(500) == true)
    #expect(noDVR.isAtLiveEdge(499) == false)

    let dvr = LiveSeekWindow(start: 100, end: 1000, liveEdgeTolerance: 15)!
    #expect(dvr.supportsDVR == true)
    #expect(dvr.duration == 900)
    #expect(dvr.liveEdgeTarget == 1000)
    #expect(dvr.clamp(50) == 100)
    #expect(dvr.clamp(500) == 500)
    #expect(dvr.clamp(1200) == 1000)
    #expect(dvr.clamp(.nan) == nil)
    #expect(dvr.clamp(.infinity) == nil)

    #expect(dvr.isAtLiveEdge(985) == true)
    #expect(dvr.isAtLiveEdge(1000) == true)
    #expect(dvr.isAtLiveEdge(1005) == true)
    #expect(dvr.isAtLiveEdge(984.9) == false)
    #expect(dvr.isAtLiveEdge(99) == false)
    #expect(dvr.isAtLiveEdge(.nan) == false)

    let shortDVR = LiveSeekWindow(start: 100, end: 110, liveEdgeTolerance: 30)!
    #expect(shortDVR.isAtLiveEdge(100) == true)
    #expect(shortDVR.isAtLiveEdge(99.9) == false)

    #expect(dvr.distanceFromLiveEdge(985) == 15)
    #expect(dvr.distanceFromLiveEdge(50) == 900)
    #expect(dvr.distanceFromLiveEdge(1200) == 0)
    #expect(dvr.distanceFromLiveEdge(.infinity) == nil)
}

@Test func sourceFreshnessAndSignedURLRedaction() throws {
    let signedURL = URL(string: "https://media.example.org/stream/master.m3u8?token=super-secret-token&sig=abc123")!
    let candidate = try MediaCandidate(
        url: signedURL,
        pageURL: URL(string: "https://watch.example.org/live?session=private")!,
        title: "Live Stream"
    )
    let discoveredAt = Date(timeIntervalSince1970: 1_000)

    #expect(SourceFreshnessPolicy(maxAge: 0) == nil)
    #expect(SourceFreshnessPolicy(maxAge: -5) == nil)
    #expect(SourceFreshnessPolicy(maxAge: .nan) == nil)
    #expect(SourceFreshnessPolicy(maxAge: .infinity) == nil)
    #expect(SourceFreshnessPolicy(warningWindow: -1) == nil)
    #expect(SourceFreshnessPolicy(warningWindow: .nan) == nil)

    let openPolicy = SourceFreshnessPolicy()!
    let openReport = openPolicy.evaluate(candidate: candidate, discoveredAt: discoveredAt, now: Date(timeIntervalSince1970: 5_000))
    #expect(openReport.state == .fresh(remaining: nil))
    #expect(openReport.state.isUsable == true)
    #expect(openReport.state.needsRediscovery == false)
    #expect(openReport.safeSourceDescription == "https://media.example.org")
    #expect(!openReport.summary.contains("super-secret-token"))
    #expect(!openReport.summary.contains("sig"))

    let ttlPolicy = SourceFreshnessPolicy(maxAge: 300, warningWindow: 60)!
    let fresh = ttlPolicy.evaluate(candidate: candidate, discoveredAt: discoveredAt, now: Date(timeIntervalSince1970: 1_200))
    #expect(fresh.state == .fresh(remaining: 100))
    #expect(fresh.state.isUsable == true)
    #expect(fresh.state.needsRediscovery == false)

    let expiring = ttlPolicy.evaluate(candidate: candidate, discoveredAt: discoveredAt, now: Date(timeIntervalSince1970: 1_240))
    #expect(expiring.state == .expiringSoon(remaining: 60))
    #expect(expiring.state.isUsable == true)
    #expect(expiring.state.needsRediscovery == true)
    #expect(expiring.summary.contains("expiring soon"))
    #expect(!expiring.summary.contains("super-secret-token"))

    let expiredAtBoundary = ttlPolicy.evaluate(candidate: candidate, discoveredAt: discoveredAt, now: Date(timeIntervalSince1970: 1_300))
    #expect(expiredAtBoundary.state == .expired(expiredFor: 0))
    #expect(expiredAtBoundary.state.isUsable == false)
    #expect(expiredAtBoundary.state.needsRediscovery == true)
    #expect(expiredAtBoundary.summary.contains("expired"))
    #expect(!expiredAtBoundary.summary.contains("super-secret-token"))

    let earlierExplicitExpiry = Date(timeIntervalSince1970: 1_150)
    let earlierReport = ttlPolicy.evaluate(
        url: signedURL,
        discoveredAt: discoveredAt,
        expiresAt: earlierExplicitExpiry,
        now: Date(timeIntervalSince1970: 1_160)
    )
    #expect(earlierReport.expiresAt == earlierExplicitExpiry)
    #expect(earlierReport.state == .expired(expiredFor: 10))

    let laterExplicitExpiry = Date(timeIntervalSince1970: 2_000)
    let laterReport = ttlPolicy.evaluate(
        url: signedURL,
        discoveredAt: discoveredAt,
        expiresAt: laterExplicitExpiry,
        now: Date(timeIntervalSince1970: 1_250)
    )
    #expect(laterReport.expiresAt == Date(timeIntervalSince1970: 1_300))
    #expect(laterReport.state == .expiringSoon(remaining: 50))
}

@Test func variantsWithUnusableHeightsSortLastInAStableOrder() throws {
    func variant(_ name: String, height: Int?, bandwidth: Int?) throws -> HLSVariant {
        HLSVariant(url: try #require(URL(string: "https://cdn.example.org/\(name).m3u8")), height: height, bandwidth: bandwidth)
    }
    let zeroHeight = try variant("zero", height: 0, bandwidth: 9_000_000)
    let mirrorA = try variant("a", height: 360, bandwidth: 800_000)
    let mirrorB = try variant("b", height: 360, bandwidth: 800_000)

    // Mirrors with equal quality keep one order, so the picker does not reshuffle after a reload.
    for input in [[zeroHeight, mirrorB, mirrorA], [mirrorA, mirrorB, zeroHeight]] {
        #expect(PlaybackQualityPolicy.orderedVariants(input) == [mirrorA, mirrorB, zeroHeight])
    }
    let capped = PlaybackQualityPolicy.selectVariant(from: [zeroHeight, mirrorA], preference: .maxHeight(240))
    #expect(capped?.variant == mirrorA)
    #expect(capped?.isFallback == true)
    #expect(PlaybackQualityPolicy.selectVariant(from: [zeroHeight], preference: .auto)?.label == "9000 kbps")
}

@Test func liveWindowWithoutToleranceIsLiveOnlyAtItsEnd() throws {
    let window = try #require(LiveSeekWindow(start: 0, end: 60, liveEdgeTolerance: 0))
    #expect(window.isAtLiveEdge(60))
    #expect(!window.isAtLiveEdge(59.9))
    // The end moved on since the position was read.
    #expect(window.isAtLiveEdge(61))
    #expect(window.clamp(-5) == 0)
    #expect(!window.isAtLiveEdge(-5))
    #expect(window.distanceFromLiveEdge(45) == 15)
    #expect(window.distanceFromLiveEdge(90) == 0)
    #expect(window.distanceFromLiveEdge(.nan) == nil)
}

@Test func liveWindowRejectsInvalidBoundsAndSourceFreshnessTracksUsability() throws {
    #expect(LiveSeekWindow(start: -1, end: 10) == nil)
    #expect(LiveSeekWindow(start: 20, end: 10) == nil)
    #expect(LiveSeekWindow(start: 0, end: 10, liveEdgeTolerance: -1) == nil)
    #expect(LiveSeekWindow(start: .nan, end: 10) == nil)
    #expect(LiveSeekWindow(start: 0, end: .infinity) == nil)

    let fresh = SourceFreshnessState.fresh(remaining: 300)
    #expect(fresh.isUsable)
    #expect(!fresh.needsRediscovery)

    let expiring = SourceFreshnessState.expiringSoon(remaining: 20)
    #expect(expiring.isUsable)
    #expect(expiring.needsRediscovery)

    let expired = SourceFreshnessState.expired(expiredFor: 10)
    #expect(!expired.isUsable)
    #expect(expired.needsRediscovery)
}

@Test func orderedVariantsFastPathAndMaxBandwidthFallbackMatchUnsortedInput() throws {
    let v1080 = HLSVariant(url: try #require(URL(string: "https://cdn.example.org/1080.m3u8")), height: 1080, bandwidth: 5_000_000)
    let v720 = HLSVariant(url: try #require(URL(string: "https://cdn.example.org/720.m3u8")), height: 720, bandwidth: 2_500_000)
    let v480 = HLSVariant(url: try #require(URL(string: "https://cdn.example.org/480.m3u8")), height: 480, bandwidth: 1_000_000)
    let unknownBW = HLSVariant(url: try #require(URL(string: "https://cdn.example.org/nobw.m3u8")), height: 360, bandwidth: nil)

    let preSorted = [v1080, v720, v480, unknownBW]
    #expect(PlaybackQualityPolicy.orderedVariants(preSorted) == preSorted)
    #expect(PlaybackQualityPolicy.orderedVariants([v480, v1080, unknownBW, v720]) == preSorted)

    let fallback = PlaybackQualityPolicy.selectVariant(from: preSorted, preference: .maxBandwidth(500_000))
    #expect(fallback?.variant == v480)
    #expect(fallback?.isFallback == true)
}

@Test func orderedVariantsFastPathMatchesUnsortedAndPreservesFirstDuplicate() throws {
    let high = HLSVariant(url: URL(string: "https://cdn.example.org/a.m3u8")!, height: 1080, bandwidth: 5_000_000)
    let dupDifferentHeight = HLSVariant(url: URL(string: "https://cdn.example.org/a.m3u8")!, height: 360, bandwidth: 500_000)
    let low = HLSVariant(url: URL(string: "https://cdn.example.org/b.m3u8")!, height: 480, bandwidth: 1_200_000)

    let preSorted = [high, low]
    #expect(PlaybackQualityPolicy.orderedVariants(preSorted) == [high, low])
    #expect(PlaybackQualityPolicy.orderedVariants([high, dupDifferentHeight, low]) == [high, low])
    #expect(PlaybackQualityPolicy.orderedVariants([low, high]) == [high, low])
    #expect(PlaybackQualityPolicy.selectVariant(from: preSorted, preference: .maxBandwidth(100_000))?.variant == low)
}
