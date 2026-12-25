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
}
