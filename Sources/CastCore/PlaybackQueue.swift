import Foundation

public struct PlaybackQueue: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public private(set) var items: [MediaCandidate] = []
    public private(set) var phase: PlaybackPhase = .idle
    private var itemIDs: Set<String> = []
    public var current: MediaCandidate? { items.first }
    public var description: String { "PlaybackQueue(phase: \(phase), items: \(items.map(\.safeDescription)))" }
    public var debugDescription: String { description }
    public init() {}

    public func contains(id: String) -> Bool {
        itemIDs.contains(id)
    }

    public func index(of id: String) -> Int? {
        guard itemIDs.contains(id) else { return nil }
        return items.firstIndex { $0.id == id }
    }

    @discardableResult public mutating func enqueue(_ candidate: MediaCandidate) -> Bool {
        guard itemIDs.insert(candidate.id).inserted else { return false }
        items.append(candidate)
        return true
    }

    public mutating func setPhase(_ phase: PlaybackPhase) { self.phase = phase }
    public mutating func fail(_ message: String) { phase = .failed(message) }
    public mutating func disconnect() { phase = .disconnected }

    public mutating func finishCurrent() {
        guard !items.isEmpty else { return }
        let removed = items.removeFirst()
        itemIDs.remove(removed.id)
        phase = items.isEmpty ? .idle : .loading
    }

    /// Swaps in a renewed source for the current item and keeps the rest of the queue in order.
    public mutating func replaceCurrent(with candidate: MediaCandidate) {
        if items.isEmpty {
            items.append(candidate)
            itemIDs.insert(candidate.id)
            phase = .loading
            return
        }
        let previousHeadID = items[0].id
        if previousHeadID != candidate.id {
            itemIDs.remove(previousHeadID)
        }
        items[0] = candidate
        if itemIDs.contains(candidate.id), items.count > 1 {
            // Candidate already existed later in the queue: remove the duplicate tail entry in place.
            var writeIndex = 1
            for readIndex in 1..<items.count {
                if items[readIndex].id != candidate.id {
                    if writeIndex != readIndex {
                        items[writeIndex] = items[readIndex]
                    }
                    writeIndex += 1
                }
            }
            if writeIndex < items.count {
                items.removeSubrange(writeIndex..<items.count)
            }
        }
        itemIDs.insert(candidate.id)
        phase = .loading
    }

    public mutating func remove(id: String) {
        guard itemIDs.remove(id) != nil else { return }
        items.removeAll { $0.id == id }
        if items.isEmpty { phase = .idle }
    }

    /// Moves a queued item from `sourceIndex` to `destinationIndex` without touching `itemIDs`.
    @discardableResult
    public mutating func moveItem(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        guard items.indices.contains(sourceIndex),
              items.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else {
            return false
        }
        let moved = items.remove(at: sourceIndex)
        items.insert(moved, at: destinationIndex)
        return true
    }

    public mutating func removePrivateItems() {
        var removedAny = false
        for item in items where item.isPrivate {
            itemIDs.remove(item.id)
            removedAny = true
        }
        if removedAny {
            items.removeAll(where: \.isPrivate)
        }
        if items.isEmpty { phase = .idle }
    }

    public mutating func clear() {
        items.removeAll()
        itemIDs.removeAll(keepingCapacity: true)
        phase = .idle
    }
}
