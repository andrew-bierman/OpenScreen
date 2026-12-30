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
        var mask: UInt8 = 0
        for candidate in candidates {
            switch candidate.kind {
            case .hls: mask |= 1
            case .progressive: mask |= 2
            case .dash: mask |= 4
            case .unknown: break
            }
            if mask == 0b111 { break }
        }
        var filters: [MediaKindFilter] = [.all]
        filters.reserveCapacity(4)
        if (mask & 1) != 0 { filters.append(.hls) }
        if (mask & 2) != 0 { filters.append(.progressive) }
        if (mask & 4) != 0 { filters.append(.dash) }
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
        if trimmed.isEmpty && kind == .all && sort == .detected {
            return candidates
        }

        if sort == .detected {
            var filtered: [MediaCandidate] = []
            filtered.reserveCapacity(candidates.count)
            for candidate in candidates {
                guard kind.matches(candidate.kind) else { continue }
                if !trimmed.isEmpty, !matchesQuery(candidate, trimmed) { continue }
                filtered.append(candidate)
            }
            return filtered
        }

        var indexed: [(offset: Int, candidate: MediaCandidate)] = []
        indexed.reserveCapacity(candidates.count)
        for (offset, candidate) in candidates.enumerated() {
            guard kind.matches(candidate.kind) else { continue }
            if !trimmed.isEmpty, !matchesQuery(candidate, trimmed) { continue }
            indexed.append((offset, candidate))
        }

        if indexed.count > 1 {
            indexed.sort { lhs, rhs in
                let lhsRank = qualityRank(for: lhs.candidate)
                let rhsRank = qualityRank(for: rhs.candidate)
                if lhsRank != rhsRank {
                    return lhsRank > rhsRank
                }
                return lhs.offset < rhs.offset
            }
        }
        return indexed.map(\.candidate)
    }

    private static func matchesQuery(_ candidate: MediaCandidate, _ trimmed: String) -> Bool {
        candidate.title.localizedCaseInsensitiveContains(trimmed)
            || candidate.source.localizedCaseInsensitiveContains(trimmed)
            || candidate.qualityLabel.localizedCaseInsensitiveContains(trimmed)
            || candidate.safeDescription.localizedCaseInsensitiveContains(trimmed)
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
