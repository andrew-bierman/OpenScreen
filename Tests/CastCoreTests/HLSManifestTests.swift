import Foundation
import Testing
@testable import CastCore

@Suite("HLSManifest and HLSVariant")
struct HLSManifestTests {
    private let baseURL = URL(string: "https://example.org/streams/master.m3u8")!

    @Test func emptyAndMalformedPlaylistsReturnNoVariants() {
        #expect(HLSManifest.variants(in: "", relativeTo: baseURL).isEmpty)
        #expect(HLSManifest.variants(in: "   \n\t\n  ", relativeTo: baseURL).isEmpty)
        #expect(HLSManifest.variants(in: "#EXT-X-STREAM-INF:BANDWIDTH=1200000\n720.m3u8", relativeTo: baseURL).isEmpty)
        #expect(HLSManifest.variants(in: "#EXTM3U\n#EXTINF:6.0,\nsegment0.ts\n#EXT-X-ENDLIST", relativeTo: baseURL).isEmpty)
        #expect(HLSManifest.variants(in: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1200000", relativeTo: baseURL).isEmpty)
    }

    @Test func leadingWhitespaceBeforeHeaderIsAccepted() {
        let text = "\n  #EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\n360.m3u8\n"
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 1)
        #expect(variants[0].url.absoluteString == "https://example.org/streams/360.m3u8")
        #expect(variants[0].height == 360)
        #expect(variants[0].bandwidth == 800_000)
    }

    @Test func missingAndMalformedAttributesProduceNilFields() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:CODECS="avc1.4d401f"
        no_attrs.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=notanumber,RESOLUTION=1920xauto
        bad_attrs.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2500000
        bandwidth_only.m3u8
        #EXT-X-STREAM-INF:RESOLUTION=1280x720
        resolution_only.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 4)

        #expect(variants[0].height == nil)
        #expect(variants[0].bandwidth == nil)

        #expect(variants[1].height == nil)
        #expect(variants[1].bandwidth == nil)

        #expect(variants[2].height == nil)
        #expect(variants[2].bandwidth == 2_500_000)

        #expect(variants[3].height == 720)
        #expect(variants[3].bandwidth == nil)
    }

    @Test func duplicateVariantURLsKeepFirstEntry() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=854x480
        variant.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080
        https://example.org/streams/variant.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 1)
        #expect(variants[0].bandwidth == 1_000_000)
        #expect(variants[0].height == 480)
        #expect(variants[0].id == "https://example.org/streams/variant.m3u8")
    }

    @Test func consecutiveStreamInfAndInterleavedComments() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=640x360
        #EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=1280x720
        # a comment before URI
        720.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 1)
        #expect(variants[0].bandwidth == 1_500_000)
        #expect(variants[0].height == 720)
    }

    @Test func nonNetworkVariantURLsAreFilteredOut() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1000000
        file:///private/var/mobile/stream.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000
        https://user:pass@example.org/secret.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000
        https://cdn.example.org/valid.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 1)
        #expect(variants[0].url.absoluteString == "https://cdn.example.org/valid.m3u8")
    }

    @Test func oversizedManifestIsRejected() {
        let padding = String(repeating: "a", count: 2_000_001)
        let text = "#EXTM3U\n# \(padding)\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\n720.m3u8"
        #expect(HLSManifest.variants(in: text, relativeTo: baseURL).isEmpty)
    }

    @Test func variantEquatableAndIdentifiable() {
        let url = URL(string: "https://example.org/720.m3u8")!
        let a = HLSVariant(url: url, height: 720, bandwidth: 1_200_000)
        let b = HLSVariant(url: url, height: 720, bandwidth: 1_200_000)
        let c = HLSVariant(url: url, height: 1080, bandwidth: 4_000_000)
        #expect(a == b)
        #expect(a != c)
        #expect(a.id == url.absoluteString)
    }

    @Test func liveVsVODDetection() {
        let liveEvent = """
        #EXTM3U
        #EXT-X-PLAYLIST-TYPE:EVENT
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        seg1.ts
        """
        let vod = """
        #EXTM3U
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        seg1.ts
        #EXT-X-ENDLIST
        """
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1200000
        720.m3u8
        """
        let missingHeader = "#EXTINF:6.0,\nseg1.ts"

        #expect(HLSManifest.isLive(liveEvent))
        #expect(!HLSManifest.isLive(vod))
        #expect(!HLSManifest.isLive(master))
        #expect(!HLSManifest.isLive(missingHeader))
        #expect(!HLSManifest.isLive(""))
    }

    @Test func attributeNamesInsideQuotedStringsAreNotAttributes() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:NAME="Low, BANDWIDTH=1,RESOLUTION=1x1",BANDWIDTH=2500000,RESOLUTION=1280x720
        720.m3u8
        #EXT-X-STREAM-INF:CODECS="avc1.4d401f,mp4a.40.2",BANDWIDTH=800000,RESOLUTION=640x360
        360.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.map(\.bandwidth) == [2_500_000, 800_000])
        #expect(variants.map(\.height) == [720, 360])
    }

    @Test func rejectedVariantDoesNotLendItsAttributesToTheNextURI() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
        file:///private/1080.m3u8
        stray.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        360.m3u8
        """
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.map(\.url.lastPathComponent) == ["360.m3u8"])
        #expect(variants.first?.height == 360)
    }

    @Test func averageBandwidthDoesNotShadowBandwidthAndCRLFParsesCleanly() {
        let text = "#EXTM3U\r\n#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=900000,BANDWIDTH=1500000,RESOLUTION=1280x720\r\n720.m3u8\r\n#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=500000\r\n500.m3u8\r\n"
        let variants = HLSManifest.variants(in: text, relativeTo: baseURL)
        #expect(variants.count == 2)
        #expect(variants[0].bandwidth == 1_500_000)
        #expect(variants[0].height == 720)
        #expect(variants[1].bandwidth == nil)
    }
}
