import Foundation
import Testing
@testable import CastCore

@Suite("PlaybackQueue in-place mutations and index coherence")
struct PlaybackQueuePerfTests {
    private func makeCandidate(
        _ name: String,
        isPrivate: Bool = false
    ) throws -> MediaCandidate {
        let url = URL(string: "https://cdn.example.com/\(name).m3u8")!
        let page = URL(string: "https://example.com/watch/\(name)")!
        return try MediaCandidate(url: url, pageURL: page, title: name, isPrivate: isPrivate)
    }

    @Test("replaceCurrent on empty queue inserts head and updates itemIDs")
    func replaceCurrentOnEmptyQueue() throws {
        var queue = PlaybackQueue()
        let a = try makeCandidate("a")

        queue.replaceCurrent(with: a)

        #expect(queue.items == [a])
        #expect(queue.current == a)
        #expect(queue.contains(id: a.id))
        #expect(queue.index(of: a.id) == 0)
        #expect(queue.phase == .loading)
    }

    @Test("replaceCurrent evicts old head ID and deduplicates matching tail item")
    func replaceCurrentDeduplicatesTailAndEvictsOldHead() throws {
        var queue = PlaybackQueue()
        let a = try makeCandidate("a")
        let b = try makeCandidate("b")
        let c = try makeCandidate("c")
        let d = try makeCandidate("d")
        queue.enqueue(a)
        queue.enqueue(b)
        queue.enqueue(c)
        queue.enqueue(d)

        // Replacing head with `c` (already in tail) must remove `a` and deduplicate `c`.
        queue.replaceCurrent(with: c)

        #expect(queue.items == [c, b, d])
        #expect(!queue.contains(id: a.id))
        #expect(queue.contains(id: c.id))
        #expect(queue.contains(id: b.id))
        #expect(queue.contains(id: d.id))
        #expect(queue.index(of: c.id) == 0)
        #expect(queue.index(of: d.id) == 2)
        // Re-enqueuing `a` must now succeed since `a` was evicted from itemIDs.
        let reEnqueuedA = queue.enqueue(a)
        #expect(reEnqueuedA)
        #expect(queue.items.count == 4)
    }

    @Test("removePrivateItems keeps itemIDs coherent and resets phase when emptied")
    func removePrivateItemsCoherence() throws {
        var queue = PlaybackQueue()
        let pub1 = try makeCandidate("pub1", isPrivate: false)
        let priv1 = try makeCandidate("priv1", isPrivate: true)
        let pub2 = try makeCandidate("pub2", isPrivate: false)
        let priv2 = try makeCandidate("priv2", isPrivate: true)
        queue.enqueue(pub1)
        queue.enqueue(priv1)
        queue.enqueue(pub2)
        queue.enqueue(priv2)
        queue.setPhase(.playing)

        queue.removePrivateItems()

        #expect(queue.items == [pub1, pub2])
        #expect(queue.contains(id: pub1.id))
        #expect(queue.contains(id: pub2.id))
        #expect(!queue.contains(id: priv1.id))
        #expect(!queue.contains(id: priv2.id))
        #expect(queue.phase == .playing)
        // Private item ID was removed from itemIDs so a future re-enqueue works.
        let reEnqueuedPriv = queue.enqueue(priv1)
        #expect(reEnqueuedPriv)

        // Removing all items via removePrivateItems flips phase to .idle.
        var privateOnly = PlaybackQueue()
        privateOnly.enqueue(priv2)
        privateOnly.setPhase(.playing)
        privateOnly.removePrivateItems()
        #expect(privateOnly.items.isEmpty)
        #expect(!privateOnly.contains(id: priv2.id))
        #expect(privateOnly.phase == .idle)
    }

    @Test("moveItem reorders items cleanly and preserves index lookup")
    func moveItemReordering() throws {
        var queue = PlaybackQueue()
        let a = try makeCandidate("a")
        let b = try makeCandidate("b")
        let c = try makeCandidate("c")
        queue.enqueue(a)
        queue.enqueue(b)
        queue.enqueue(c)

        let movedValid = queue.moveItem(from: 2, to: 1)
        #expect(movedValid)
        #expect(queue.items == [a, c, b])
        #expect(queue.index(of: c.id) == 1)
        #expect(queue.index(of: b.id) == 2)
        let movedSame = queue.moveItem(from: 1, to: 1)
        let movedNeg = queue.moveItem(from: -1, to: 0)
        let movedOut = queue.moveItem(from: 0, to: 5)
        #expect(!movedSame)
        #expect(!movedNeg)
        #expect(!movedOut)
    }
}
