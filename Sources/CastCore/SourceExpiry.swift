import Foundation

/// Reads the expiry that a signed media link declares in its own query.
/// A nil result means "unknown", never "does not expire".
public enum SourceExpiry {
    private static let timestampKeys: Set<String> = ["exp", "expire", "expires"]
    /// Seconds from 2001 to 2100. Smaller numbers are durations or counters, not dates.
    private static let plausibleSeconds: Range<TimeInterval> = 1_000_000_000..<4_102_444_800

    public static func declared(in url: URL) -> Date? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let timestamps = items
            .filter { timestampKeys.contains($0.name.lowercased()) }
            .compactMap { item in item.value.flatMap { timestamp($0) } }
        // Several expiries can apply to one link; the earliest one ends access.
        return (timestamps + ["x-amz", "x-goog"].compactMap { presigned(prefix: $0, in: items) }).min()
    }

    private static func timestamp(_ value: String) -> Date? {
        guard let number = TimeInterval(value), number.isFinite else { return nil }
        let seconds = number >= 1_000_000_000_000 ? number / 1000 : number
        return plausibleSeconds.contains(seconds) ? Date(timeIntervalSince1970: seconds) : nil
    }

    private static let presignedDateLock = NSLock()
    private static let presignedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }()

    /// S3 and Google Cloud Storage sign a start date and a lifetime in seconds.
    private static func presigned(prefix: String, in items: [URLQueryItem]) -> Date? {
        func value(_ name: String) -> String? {
            items.first { $0.name.lowercased() == "\(prefix)-\(name)" }?.value
        }
        guard let date = value("date"), let lifetime = value("expires").flatMap({ TimeInterval($0) }),
              lifetime.isFinite, lifetime > 0 else { return nil }
        return presignedDateLock.withLock { presignedDateFormatter.date(from: date) }?.addingTimeInterval(lifetime)
    }
}
