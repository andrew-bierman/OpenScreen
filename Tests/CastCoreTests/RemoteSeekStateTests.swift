import Foundation
import Testing
@testable import CastCore

private let start = Date(timeIntervalSince1970: 1_000)

@Test func skipForwardShowsTheTargetUntilTheTVArrives() {
    var seek = RemoteSeekState()
    seek.receive(position: 30, at: start)
    #expect(seek.skip(by: 30, duration: 120, at: start) == 60)
    #expect(seek.displayedPosition == 60)
    seek.receive(position: 31, at: start.addingTimeInterval(1))
    #expect(seek.displayedPosition == 60)
    seek.receive(position: 60.4, at: start.addingTimeInterval(2))
    #expect(seek.displayedPosition == 60.4)
    seek.receive(position: 61.4, at: start.addingTimeInterval(3))
    #expect(seek.displayedPosition == 61.4)
}

@Test func dragDoesNotJumpBackWhileTheNextStatusIsOnItsWay() {
    var seek = RemoteSeekState()
    seek.receive(position: 30, at: start)
    seek.drag(to: 50)
    seek.drag(to: 90)
    seek.receive(position: 31, at: start.addingTimeInterval(20))
    #expect(seek.displayedPosition == 90, "A drag lasts as long as the finger does")
    #expect(seek.release(at: start.addingTimeInterval(20)) == 90)
    seek.receive(position: 32, at: start.addingTimeInterval(21))
    #expect(seek.displayedPosition == 90)
    #expect(seek.release(at: start.addingTimeInterval(21)) == nil)
}

@Test func aTVThatNeverArrivesWinsAfterThreeSeconds() {
    var seek = RemoteSeekState()
    seek.receive(position: 10, at: start)
    _ = seek.skip(by: 30, duration: 120, at: start)
    seek.receive(position: 12.9, at: start.addingTimeInterval(2.9))
    #expect(seek.displayedPosition == 40)
    seek.receive(position: 13, at: start.addingTimeInterval(3))
    #expect(seek.displayedPosition == 13)
}

@Test func skipsAddUpAndStopAtBothEnds() {
    var seek = RemoteSeekState()
    seek.receive(position: 5, at: start)
    #expect(seek.skip(by: -10, duration: 120, at: start) == 0)
    #expect(seek.skip(by: 30, duration: 120, at: start) == 30)
    #expect(seek.skip(by: 30, duration: 120, at: start) == 60)
    seek.receive(position: 110, at: start.addingTimeInterval(5))
    #expect(seek.skip(by: 30, duration: 120, at: start.addingTimeInterval(5)) == 120)
}
