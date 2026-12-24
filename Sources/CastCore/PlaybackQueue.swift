import Foundation
public struct PlaybackQueue: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public private(set) var items: [MediaCandidate] = []
    public private(set) var phase: PlaybackPhase = .idle
    public var current: MediaCandidate? { items.first }
    public var description: String { "PlaybackQueue(phase: \(phase), items: \(items.map(\.safeDescription)))" }
    public var debugDescription: String { description }
    public init() {}
    @discardableResult public mutating func enqueue(_ candidate: MediaCandidate) -> Bool {
        guard !items.contains(where: { $0.id == candidate.id }) else { return false }
        items.append(candidate); return true
    }
    public mutating func setPhase(_ phase: PlaybackPhase) { self.phase = phase }
    public mutating func fail(_ message: String) { phase = .failed(message) }
    public mutating func disconnect() { phase = .disconnected }
    public mutating func finishCurrent() {
        guard !items.isEmpty else { return }
        items.removeFirst(); phase = items.isEmpty ? .idle : .loading
    }
    /// Swaps in a renewed source for the current item and keeps the rest of the queue in order.
    public mutating func replaceCurrent(with candidate: MediaCandidate) {
        items = [candidate] + items.dropFirst().filter { $0.id != candidate.id }
        phase = .loading
    }
    public mutating func remove(id: String) { items.removeAll { $0.id == id }; if items.isEmpty { phase = .idle } }
    public mutating func removePrivateItems() { items.removeAll(where: \.isPrivate); if items.isEmpty { phase = .idle } }
    public mutating func clear() { items.removeAll(); phase = .idle }
}
