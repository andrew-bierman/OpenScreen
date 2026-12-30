import Foundation
import Testing
@testable import CastCore

@Suite("PlaybackQueue")
struct PlaybackQueueTests {
    private func makeCandidate(_ path: String, isPrivate: Bool = false) throws -> MediaCandidate {
        try MediaCandidate(
            url: URL(string: "https://example.org/\(path)")!,
            pageURL: URL(string: "https://example.org")!,
            title: path,
            isPrivate: isPrivate
        )
    }

    @Test func initialStateIsEmptyAndIdle() {
        let queue = PlaybackQueue()
        #expect(queue.items.isEmpty)
        #expect(queue.phase == .idle)
        #expect(queue.current == nil)
    }

    @Test func enqueueDeduplicatesAndPreservesOrder() throws {
        let first = try makeCandidate("1.mp4")
        let second = try makeCandidate("2.mp4")
        var queue = PlaybackQueue()

        let firstInserted = queue.enqueue(first)
        let firstDuplicate = queue.enqueue(first)
        let secondInserted = queue.enqueue(second)
        #expect(firstInserted)
        #expect(!firstDuplicate)
        #expect(secondInserted)
        #expect(queue.items == [first, second])
        #expect(queue.current == first)
    }

    @Test func finishCurrentAdvancesAndTransitionsToIdleWhenEnded() throws {
        let a = try makeCandidate("a.mp4")
        let b = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()

        // Calling finishCurrent on empty queue is a no-op.
        queue.finishCurrent()
        #expect(queue.items.isEmpty)
        #expect(queue.phase == .idle)

        queue.enqueue(a)
        queue.enqueue(b)
        queue.setPhase(.playing)

        // Skipping/finishing first moves to next item in .loading phase.
        queue.finishCurrent()
        #expect(queue.current == b)
        #expect(queue.items == [b])
        #expect(queue.phase == .loading)

        // Finishing last item transitions queue to empty + .idle.
        queue.finishCurrent()
        #expect(queue.current == nil)
        #expect(queue.items.isEmpty)
        #expect(queue.phase == .idle)
    }

    @Test func removeByIdHandlesMissingNonLastAndLastItems() throws {
        let a = try makeCandidate("a.mp4")
        let b = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()
        queue.enqueue(a)
        queue.enqueue(b)
        queue.setPhase(.playing)

        queue.remove(id: "https://example.org/nonexistent.mp4")
        #expect(queue.items == [a, b])
        #expect(queue.phase == .playing)

        queue.remove(id: a.id)
        #expect(queue.items == [b])
        #expect(queue.current == b)
        #expect(queue.phase == .playing)

        queue.remove(id: b.id)
        #expect(queue.items.isEmpty)
        #expect(queue.current == nil)
        #expect(queue.phase == .idle)
    }

    @Test func removePrivateItemsResetsToIdleOnlyWhenEmptied() throws {
        let pub = try makeCandidate("public.mp4", isPrivate: false)
        let priv1 = try makeCandidate("priv1.mp4", isPrivate: true)
        let priv2 = try makeCandidate("priv2.mp4", isPrivate: true)
        var queue = PlaybackQueue()
        queue.enqueue(priv1)
        queue.enqueue(pub)
        queue.enqueue(priv2)
        queue.setPhase(.paused)

        queue.removePrivateItems()
        #expect(queue.items == [pub])
        #expect(queue.phase == .paused)

        // Queue with only private items resets to .idle when cleared.
        var privateOnly = PlaybackQueue()
        privateOnly.enqueue(priv1)
        privateOnly.setPhase(.playing)
        privateOnly.removePrivateItems()
        #expect(privateOnly.items.isEmpty)
        #expect(privateOnly.phase == .idle)
    }

    @Test func replaceCurrentKeepsTheRestWithoutDuplicates() throws {
        let expired = try makeCandidate("a.mp4?exp=1")
        let renewed = try makeCandidate("a.mp4?exp=2")
        let next = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()
        queue.enqueue(expired)
        queue.enqueue(next)
        queue.enqueue(renewed)
        queue.fail("Expired")

        queue.replaceCurrent(with: renewed)
        #expect(queue.items == [renewed, next])
        #expect(queue.phase == .loading)

        var empty = PlaybackQueue()
        empty.replaceCurrent(with: renewed)
        #expect(empty.items == [renewed])
    }

    @Test func clearAndReEnqueueTransitionsCleanly() throws {
        let a = try makeCandidate("a.mp4")
        let b = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()

        queue.enqueue(a)
        queue.fail("Network timeout")
        #expect(queue.phase == .failed("Network timeout"))

        queue.clear()
        #expect(queue.items.isEmpty)
        #expect(queue.current == nil)
        #expect(queue.phase == .idle)

        // Empty-to-nonempty after clear (retry / fresh load).
        let reEnqueued = queue.enqueue(b)
        #expect(reEnqueued)
        queue.setPhase(.loading)
        #expect(queue.current == b)
        #expect(queue.phase == .loading)
    }

    @Test func phaseTransitionsCoverAllStates() throws {
        let a = try makeCandidate("a.mp4")
        var queue = PlaybackQueue()
        queue.enqueue(a)

        queue.setPhase(.loading)
        #expect(queue.phase == .loading)
        queue.setPhase(.playing)
        #expect(queue.phase == .playing)
        queue.setPhase(.paused)
        #expect(queue.phase == .paused)
        queue.disconnect()
        #expect(queue.phase == .disconnected)
        queue.fail("Decode error")
        #expect(queue.phase == .failed("Decode error"))
        // Retry from failed state keeps current item and sets loading.
        queue.setPhase(.loading)
        #expect(queue.current == a)
        #expect(queue.phase == .loading)
    }

    @Test func renewedSourceFinishesIntoTheNextItemAndFreesTheOldLink() throws {
        let expired = try makeCandidate("a.mp4?exp=1")
        let renewed = try makeCandidate("a.mp4?exp=2")
        let next = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()
        queue.enqueue(expired)
        queue.enqueue(next)

        queue.replaceCurrent(with: renewed)
        // The expired link is no longer queued, so it does not block a later add.
        let expiredInserted = queue.enqueue(expired)
        let renewedInserted = queue.enqueue(renewed)
        #expect(expiredInserted)
        #expect(!renewedInserted)

        queue.finishCurrent()
        #expect(queue.items == [next, expired])
        #expect(queue.phase == .loading)
        // A finished video can be queued again.
        let replayed = queue.enqueue(renewed)
        #expect(replayed)
    }

    @Test func removingAWaitingItemKeepsTheCurrentFailure() throws {
        let failed = try makeCandidate("a.mp4")
        let waiting = try makeCandidate("b.mp4")
        var queue = PlaybackQueue()
        queue.enqueue(failed)
        queue.enqueue(waiting)
        queue.fail("Source expired")

        queue.remove(id: waiting.id)
        #expect(queue.current == failed)
        #expect(queue.phase == .failed("Source expired"))
    }

    @Test func containsIndexStaysSynchronizedAcrossAllMutations() throws {
        let a = try makeCandidate("a.mp4")
        let b = try makeCandidate("b.mp4", isPrivate: true)
        let c = try makeCandidate("c.mp4")
        var queue = PlaybackQueue()
        #expect(!queue.contains(id: a.id))

        queue.enqueue(a)
        queue.enqueue(b)
        #expect(queue.contains(id: a.id))
        #expect(queue.contains(id: b.id))
        #expect(!queue.contains(id: c.id))

        queue.replaceCurrent(with: c)
        #expect(!queue.contains(id: a.id))
        #expect(queue.contains(id: c.id))
        #expect(queue.contains(id: b.id))

        queue.removePrivateItems()
        #expect(!queue.contains(id: b.id))
        #expect(queue.contains(id: c.id))

        queue.finishCurrent()
        #expect(!queue.contains(id: c.id))

        queue.enqueue(a)
        queue.clear()
        #expect(!queue.contains(id: a.id))
    }
}
