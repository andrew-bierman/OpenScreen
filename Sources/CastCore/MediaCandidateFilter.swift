import Foundation

/// Filter options for discovered media streams in Detected Media.
public enum MediaKindFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case hls
    case progressive
    case dash

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: "All"
        case .hls: "HLS"
        case .progressive: "MP4"
        case .dash: "DASH"
        }
    }

    public func matches(_ kind: MediaKind) -> Bool {
        switch self {
        case .all: true
        case .hls: kind == .hls
        case .progressive: kind == .progressive
        case .dash: kind == .dash
        }
    }
}

/// Sort orders for discovered media streams in Detected Media.
public enum MediaSortOrder: String, CaseIterable, Identifiable, Sendable {
    case detected
    case highestQuality

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .detected: "Detected Order"
        case .highestQuality: "Highest Quality"
        }
    }
}

/// Pure filtering and sorting logic for `MediaCandidate` collections.
public enum MediaCandidateFilter {
    /// Returns `.all` followed by only the stream kinds present in `candidates`.
    public static func availableFilters(for candidates: [MediaCandidate]) -> [MediaKindFilter] {
        var present: Set<MediaKind> = []
        present.reserveCapacity(4)
        for candidate in candidates {
            present.insert(candidate.kind)
        }
        var filters: [MediaKindFilter] = [.all]
        if present.contains(.hls) { filters.append(.hls) }
        if present.contains(.progressive) { filters.append(.progressive) }
        if present.contains(.dash) { filters.append(.dash) }
        return filters
    }

    /// Filters `candidates` by stream kind and search query, then sorts using `sort`.
    public static func apply(
        to candidates: [MediaCandidate],
        query: String = "",
        kind: MediaKindFilter = .all,
        sort: MediaSortOrder = .detected
    ) -> [MediaCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var indexed: [(offset: Int, candidate: MediaCandidate)] = []
        indexed.reserveCapacity(candidates.count)

        for (offset, candidate) in candidates.enumerated() {
            guard kind.matches(candidate.kind) else { continue }
            if !trimmed.isEmpty {
                let matches = candidate.title.localizedCaseInsensitiveContains(trimmed)
                    || candidate.source.localizedCaseInsensitiveContains(trimmed)
                    || candidate.qualityLabel.localizedCaseInsensitiveContains(trimmed)
                    || candidate.safeDescription.localizedCaseInsensitiveContains(trimmed)
                guard matches else { continue }
            }
            indexed.append((offset, candidate))
        }

        switch sort {
        case .detected:
            return indexed.map(\.candidate)
        case .highestQuality:
            indexed.sort { lhs, rhs in
                let lhsRank = qualityRank(for: lhs.candidate)
                let rhsRank = qualityRank(for: rhs.candidate)
                if lhsRank != rhsRank {
                    return lhsRank > rhsRank
                }
                return lhs.offset < rhs.offset
            }
            return indexed.map(\.candidate)
        }
    }

    private static func qualityRank(for candidate: MediaCandidate) -> (Int, Int) {
        let heightScore = candidate.height ?? -1
        let kindScore: Int = switch candidate.kind {
        case .hls: 3
        case .progressive: 2
        case .dash: 1
        case .unknown: 0
        }
        return (heightScore, kindScore)
    }
}
