import Foundation
import Testing
@testable import CastCore

@Suite("SourceExpiry")
struct SourceExpiryTests {
    private func expiry(_ query: String) throws -> Date? {
        SourceExpiry.declared(in: try #require(URL(string: "https://media.example.org/master.m3u8\(query)")))
    }

    @Test(arguments: ["?exp=1800000000", "?token=a%2Fb&Expires=1800000000", "?expire=1800000000&sig=x", "?exp=1800000000000"])
    func readsUnixTimestamps(query: String) throws {
        #expect(try expiry(query) == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test(arguments: ["X-Amz", "X-Goog"])
    func readsPresignedDateAndLifetime(prefix: String) throws {
        // 2027-01-15T08:00:00Z is 1_800_000_000.
        #expect(try expiry("?\(prefix)-Date=20270115T080000Z&\(prefix)-Expires=900") == Date(timeIntervalSince1970: 1_800_000_900))
    }

    @Test(arguments: ["", "?token=1800000000", "?exp=", "?exp=soon", "?exp=nan", "?exp=-1", "?expires=3600",
                      "?X-Amz-Expires=900", "?X-Amz-Date=yesterday&X-Amz-Expires=900", "?X-Amz-Date=20270115T080000Z&X-Amz-Expires=0"])
    func leavesUnclearExpiryUnknown(query: String) throws {
        #expect(try expiry(query) == nil)
    }

    @Test func earliestExpiryWins() throws {
        #expect(try expiry("?expires=1800000500&exp=1800000000") == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test(arguments: [
        ("999999999", nil), ("1000000000", 1_000_000_000), ("4102444799", 4_102_444_799), ("4102444800", nil),
        // Twelve digits are still seconds, thirteen are milliseconds.
        ("999999999999", nil), ("1000000000000", 1_000_000_000), ("4102444799000", 4_102_444_799), ("4102444800000", nil)
    ] as [(String, TimeInterval?)])
    func timestampRangeBoundaries(value: String, seconds: TimeInterval?) throws {
        #expect(try expiry("?exp=\(value)") == seconds.map { Date(timeIntervalSince1970: $0) })
    }

    @Test func presignedAndExplicitExpiriesUseTheEarliestValidOne() throws {
        let presigned = "X-Amz-Date=20270115T080000Z&X-Amz-Expires=900"
        #expect(try expiry("?\(presigned)&exp=1800000100") == Date(timeIntervalSince1970: 1_800_000_100))
        #expect(try expiry("?exp=1800009999&\(presigned)") == Date(timeIntervalSince1970: 1_800_000_900))
        // A signature with an unreadable lifetime does not hide an expiry that can be read.
        #expect(try expiry("?X-Amz-Date=20270115T080000Z&X-Amz-Expires=soon&exp=1800000100") == Date(timeIntervalSince1970: 1_800_000_100))
    }

    @Test func presignedUTCParserValidatesLeapYearsAndCalendarBounds() throws {
        // 2024-02-29T12:30:45Z + 60s = 1_709_209_905
        #expect(try expiry("?X-Amz-Date=20240229T123045Z&X-Amz-Expires=60") == Date(timeIntervalSince1970: 1_709_209_905))
        // Non-leap Feb 29, out-of-range hour/minute/month, and wrong separators must return nil.
        for bad in [
            "20250229T000000Z",
            "21000229T000000Z",
            "20271301T000000Z",
            "20270431T000000Z",
            "20270115T240000Z",
            "20270115T086000Z",
            "20270115X080000Z",
            "20270115T080000"
        ] {
            #expect(try expiry("?X-Amz-Date=\(bad)&X-Amz-Expires=600") == nil, "Expected nil for \(bad)")
        }
    }
}
