import Foundation
import Testing
@testable import CastCore

@Suite("MediaCandidateFilter")
struct MediaCandidateFilterTests {
    private let pageURL = URL(string: "https://example.org/watch")!

    private func makeCandidate(
        _ urlString: String,
        title: String,
        kind: MediaKind? = nil,
        source: String = "Page video",
        height: Int? = nil
    ) throws -> MediaCandidate {
        try MediaCandidate(
            url: URL(string: urlString)!,
            pageURL: pageURL,
            title: title,
            kind: kind,
            source: source,
            height: height
        )
    }

    @Test func availableFiltersOnlyIncludesPresentKinds() throws {
        let hls = try makeCandidate("https://cdn.example.org/master.m3u8", title: "Live", kind: .hls)
        let mp4 = try makeCandidate("https://cdn.example.org/clip.mp4", title: "Clip", kind: .progressive, height: 720)

        #expect(MediaCandidateFilter.availableFilters(for: []) == [.all])
        #expect(MediaCandidateFilter.availableFilters(for: [hls]) == [.all, .hls])
        #expect(MediaCandidateFilter.availableFilters(for: [mp4, hls]) == [.all, .hls, .progressive])
    }

    @Test func kindFilterIsolatesMatchingStreams() throws {
        let hls = try makeCandidate("https://cdn.example.org/master.m3u8", title: "Adaptive", kind: .hls)
        let mp4 = try makeCandidate("https://cdn.example.org/clip.mp4", title: "Clip", kind: .progressive, height: 1080)
        let dash = try makeCandidate("https://cdn.example.org/stream.mpd", title: "DASH", kind: .dash)
        let all = [hls, mp4, dash]

        #expect(MediaCandidateFilter.apply(to: all, kind: .hls) == [hls])
        #expect(MediaCandidateFilter.apply(to: all, kind: .progressive) == [mp4])
        #expect(MediaCandidateFilter.apply(to: all, kind: .dash) == [dash])
        #expect(MediaCandidateFilter.apply(to: all, kind: .all) == all)
    }

    @Test func queryMatchesTitleSourceHostAndQualityCaseInsensitively() throws {
        let hls = try makeCandidate("https://live.alpha.example/stream.m3u8", title: "Keynote Stream", kind: .hls, source: "Network fetch")
        let hd = try makeCandidate("https://vod.beta.example/movie.mp4", title: "Trailer", kind: .progressive, source: "HTML video", height: 1080)
        let all = [hls, hd]

        #expect(MediaCandidateFilter.apply(to: all, query: "keynote") == [hls])
        #expect(MediaCandidateFilter.apply(to: all, query: "  1080P ") == [hd])
        #expect(MediaCandidateFilter.apply(to: all, query: "beta.example") == [hd])
        #expect(MediaCandidateFilter.apply(to: all, query: "network") == [hls])
        #expect(MediaCandidateFilter.apply(to: all, query: "nonexistent").isEmpty)
        #expect(MediaCandidateFilter.apply(to: all, query: "   ") == all)
    }

    @Test func highestQualitySortRanksDeclaredResolutionsThenAdaptiveHLSWithStableTiebreaker() throws {
        let sd = try makeCandidate("https://cdn.example.org/480.mp4", title: "SD", kind: .progressive, height: 480)
        let adaptiveA = try makeCandidate("https://cdn.example.org/a.m3u8", title: "Adaptive A", kind: .hls)
        let uhd = try makeCandidate("https://cdn.example.org/2160.m3u8", title: "4K", kind: .hls, height: 2160)
        let hdA = try makeCandidate("https://cdn.example.org/1080a.mp4", title: "HD A", kind: .progressive, height: 1080)
        let hdB = try makeCandidate("https://cdn.example.org/1080b.mp4", title: "HD B", kind: .progressive, height: 1080)
        let unknown = try makeCandidate("https://cdn.example.org/raw.bin", title: "Raw", kind: .unknown)

        let sorted = MediaCandidateFilter.apply(
            to: [sd, adaptiveA, uhd, hdA, hdB, unknown],
            sort: .highestQuality
        )

        #expect(sorted == [uhd, hdA, hdB, sd, adaptiveA, unknown])
    }
}
