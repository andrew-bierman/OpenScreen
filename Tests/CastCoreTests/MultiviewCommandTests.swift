import Foundation
import Testing
@testable import CastCore

@Test func multiviewCommandsValidateSourcesAndRoundTrip() throws {
    let id = UUID()
    let commands: [ReceiverCommand] = [.addView(URL(string: "https://example.org/live.m3u8")!, title: "Live"), .removeView(id), .focusAudio(id), .expandView(id), .restoreGrid, .exitMultiview, .retryView(id)]
    for command in commands {
        #expect(command.isValid)
        #expect(try JSONDecoder().decode(ReceiverCommand.self, from: JSONEncoder().encode(command)) == command)
    }
    #expect(!ReceiverCommand.addView(URL(string: "file:///private/session")!, title: "Invalid").isValid)
    #expect(!ReceiverCommand.addView(URL(string: "https://example.org/a.mp4")!, title: String(repeating: "a", count: 2049)).isValid)
}
