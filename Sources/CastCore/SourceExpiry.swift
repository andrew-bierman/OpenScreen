import Foundation

/// Reads the expiry that a signed media link declares in its own query.
/// A nil result means "unknown", never "does not expire".
public enum SourceExpiry {
    /// Seconds from 2001 to 2100. Smaller numbers are durations or counters, not dates.
    private static let plausibleSeconds: Range<TimeInterval> = 1_000_000_000..<4_102_444_800

    public static func declared(in url: URL) -> Date? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, !items.isEmpty else {
            return nil
        }
        var earliest: Date?
        var amzDate: String?
        var amzExpires: String?
        var googDate: String?
        var googExpires: String?

        for item in items {
            let name = item.name
            if matchesASCII(name, "exp") || matchesASCII(name, "expire") || matchesASCII(name, "expires") {
                if let value = item.value, let candidate = timestamp(value) {
                    if let current = earliest {
                        if candidate < current { earliest = candidate }
                    } else {
                        earliest = candidate
                    }
                }
            } else if amzDate == nil && matchesASCII(name, "x-amz-date") {
                amzDate = item.value
            } else if amzExpires == nil && matchesASCII(name, "x-amz-expires") {
                amzExpires = item.value
            } else if googDate == nil && matchesASCII(name, "x-goog-date") {
                googDate = item.value
            } else if googExpires == nil && matchesASCII(name, "x-goog-expires") {
                googExpires = item.value
            }
        }

        for (dateText, expiresText) in [(amzDate, amzExpires), (googDate, googExpires)] {
            if let candidate = presignedDate(dateText: dateText, expiresText: expiresText) {
                if let current = earliest {
                    if candidate < current { earliest = candidate }
                } else {
                    earliest = candidate
                }
            }
        }
        return earliest
    }

    private static func timestamp(_ value: String) -> Date? {
        guard let number = TimeInterval(value), number.isFinite else { return nil }
        let seconds = number >= 1_000_000_000_000 ? number / 1000 : number
        return plausibleSeconds.contains(seconds) ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// S3 and Google Cloud Storage sign a UTC start date (`yyyyMMdd'T'HHmmss'Z'`) and a lifetime in seconds.
    private static func presignedDate(dateText: String?, expiresText: String?) -> Date? {
        guard let dateText,
              let expiresText,
              let lifetime = TimeInterval(expiresText),
              lifetime.isFinite,
              lifetime > 0,
              let start = parsePresignedUTCDate(dateText)
        else { return nil }
        return start.addingTimeInterval(lifetime)
    }

    /// Lock-free ASCII parser for `yyyyMMdd'T'HHmmss'Z'` UTC timestamps.
    private static func parsePresignedUTCDate(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count == 16, bytes[8] == 84, bytes[15] == 90 else { return nil } // 'T', 'Z'
        guard let year = parseDigits(bytes, 0..<4),
              let month = parseDigits(bytes, 4..<6), (1...12).contains(month),
              let day = parseDigits(bytes, 6..<8),
              let hour = parseDigits(bytes, 9..<11), (0...23).contains(hour),
              let minute = parseDigits(bytes, 11..<13), (0...59).contains(minute),
              let second = parseDigits(bytes, 13..<15), (0...59).contains(second)
        else { return nil }
        guard day >= 1 && day <= daysInMonth(year: year, month: month) else { return nil }

        // Howard Hinnant civil-from-days Gregorian epoch calculation (exact for all proleptic Gregorian dates).
        let adjustedYear = month <= 2 ? year - 1 : year
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let daysSinceEpoch = Int64(era * 146_097 + dayOfEra - 719_468)
        let seconds = daysSinceEpoch * 86_400 + Int64(hour * 3_600 + minute * 60 + second)
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    private static func parseDigits(_ bytes: [UInt8], _ range: Range<Int>) -> Int? {
        var value = 0
        for idx in range {
            let byte = bytes[idx]
            guard byte >= 48 && byte <= 57 else { return nil }
            value = value * 10 + Int(byte - 48)
        }
        return value
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        default: return 0
        }
    }

    private static func matchesASCII(_ value: String, _ lowercaseTarget: String) -> Bool {
        let a = value.utf8
        let b = lowercaseTarget.utf8
        guard a.count == b.count else { return false }
        var itA = a.makeIterator()
        var itB = b.makeIterator()
        while let byteA = itA.next(), let byteB = itB.next() {
            let lowered = (byteA >= 65 && byteA <= 90) ? (byteA + 32) : byteA
            if lowered != byteB { return false }
        }
        return true
    }
}
