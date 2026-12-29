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

@Test func seekingFlagsAndCancelDragTrackHoldLifecycle() {
    var seek = RemoteSeekState()
    seek.receive(position: 20, at: start)
    #expect(!seek.isDragging)
    #expect(!seek.isWaitingForReceiver)
    #expect(!seek.isSeeking)

    seek.drag(to: 75)
    #expect(seek.isDragging)
    #expect(!seek.isWaitingForReceiver)
    #expect(seek.isSeeking)

    seek.cancelDrag()
    #expect(!seek.isDragging)
    #expect(!seek.isSeeking)
    #expect(seek.displayedPosition == 20)
    #expect(seek.release(at: start) == nil)

    seek.drag(to: 90)
    #expect(seek.release(at: start) == 90)
    #expect(!seek.isDragging)
    #expect(seek.isWaitingForReceiver)
    #expect(seek.isSeeking)

    seek.receive(position: 90.5, at: start.addingTimeInterval(1))
    #expect(!seek.isWaitingForReceiver)
    #expect(!seek.isSeeking)
}

@Test func fastClockAndRemainingFormattingMatchesStandardClockNotation() {
    #expect(RemoteSeekState.formatClock(0) == "0:00")
    #expect(RemoteSeekState.formatClock(-10) == "0:00")
    #expect(RemoteSeekState.formatClock(.nan) == "0:00")
    #expect(RemoteSeekState.formatClock(.infinity) == "0:00")
    #expect(RemoteSeekState.formatClock(5.9) == "0:05")
    #expect(RemoteSeekState.formatClock(65) == "1:05")
    #expect(RemoteSeekState.formatClock(3599.9) == "59:59")
    #expect(RemoteSeekState.formatClock(3600) == "1:00:00")
    #expect(RemoteSeekState.formatClock(3665) == "1:01:05")

    #expect(RemoteSeekState.formatRemaining(position: 30, duration: 120) == "-1:30")
    #expect(RemoteSeekState.formatRemaining(position: 150, duration: 120) == "-0:00")
    #expect(RemoteSeekState.formatRemaining(position: 10, duration: 3700) == "-1:01:30")
    #expect(RemoteSeekState.formatRemaining(position: .nan, duration: 90) == "-1:30")
    #expect(RemoteSeekState.formatRemaining(position: 10, duration: .nan) == "-0:00")
}

@Test func seekCommandCoalescerReplacesConsecutiveSeeksWithoutReorderingOtherCommands() {
    var commands: [ReceiverCommand] = []
    #expect(!SeekCommandCoalescer.append(.seek(30), to: &commands, command: { $0 }))
    #expect(SeekCommandCoalescer.append(.seek(60), to: &commands, command: { $0 }))
    #expect(SeekCommandCoalescer.append(.seek(90), to: &commands, command: { $0 }))
    #expect(commands == [.seek(90)])

    #expect(!SeekCommandCoalescer.append(.pause, to: &commands, command: { $0 }))
    #expect(!SeekCommandCoalescer.append(.seek(120), to: &commands, command: { $0 }))
    #expect(SeekCommandCoalescer.append(.seek(150), to: &commands, command: { $0 }))
    #expect(commands == [.seek(90), .pause, .seek(150)])

    // Respects custom compatibility predicate (e.g. takeover boundary).
    var tagged: [(command: ReceiverCommand, takeover: Bool)] = []
    #expect(!SeekCommandCoalescer.append((.seek(10), false), to: &tagged, command: \.command, canCoalesce: { $0.takeover == $1.takeover }))
    #expect(!SeekCommandCoalescer.append((.seek(20), true), to: &tagged, command: \.command, canCoalesce: { $0.takeover == $1.takeover }))
    #expect(SeekCommandCoalescer.append((.seek(30), true), to: &tagged, command: \.command, canCoalesce: { $0.takeover == $1.takeover }))
    #expect(tagged.map(\.command) == [.seek(10), .seek(30)])
}
