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

@Test func nonFiniteAndNegativeInputsNeverPoisonDisplayedPosition() {
    var seek = RemoteSeekState()
    seek.receive(position: .nan, at: start)
    #expect(seek.displayedPosition == 0)
    seek.receive(position: .infinity, at: start)
    #expect(seek.displayedPosition == 0)
    seek.receive(position: -12, at: start)
    #expect(seek.displayedPosition == 0)

    seek.drag(to: .nan)
    #expect(seek.displayedPosition == 0)
    seek.drag(to: -5)
    #expect(seek.displayedPosition == 0)
    #expect(seek.release(at: start) == 0)

    seek.receive(position: 40, at: start.addingTimeInterval(5))
    #expect(seek.skip(by: .nan, duration: 120, at: start.addingTimeInterval(5)) == 40)
    #expect(seek.skip(by: .infinity, duration: 120, at: start.addingTimeInterval(5)) == 40)
    #expect(seek.skip(by: 15, duration: .nan, at: start.addingTimeInterval(5)) == 0)
    #expect(seek.skip(by: 15, duration: .infinity, at: start.addingTimeInterval(5)) == 0)
    #expect(seek.skip(by: 15, duration: -10, at: start.addingTimeInterval(5)) == 0)
}

@Test func toleranceBoundaryClearsWaitingHoldExactlyAtTwoSeconds() {
    var seek = RemoteSeekState()
    seek.receive(position: 10, at: start)
    _ = seek.skip(by: 30, duration: 120, at: start)
    seek.receive(position: 37.9, at: start.addingTimeInterval(1))
    #expect(seek.displayedPosition == 40)
    seek.receive(position: 38.0, at: start.addingTimeInterval(1.5))
    #expect(seek.displayedPosition == 38.0)
}
