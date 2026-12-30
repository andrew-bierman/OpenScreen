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
        items = [candidate] + items.dropFirst().filter { $0.id != candidate.id }
        itemIDs = Set(items.map(\.id))
        phase = .loading
    }

    public mutating func remove(id: String) {
        guard itemIDs.remove(id) != nil else { return }
        items.removeAll { $0.id == id }
        if items.isEmpty { phase = .idle }
    }

    public mutating func removePrivateItems() {
        let previousCount = items.count
        items.removeAll(where: \.isPrivate)
        if items.count != previousCount {
            itemIDs = Set(items.map(\.id))
        }
        if items.isEmpty { phase = .idle }
    }

    public mutating func clear() {
        items.removeAll()
        itemIDs.removeAll(keepingCapacity: true)
        phase = .idle
    }
}
