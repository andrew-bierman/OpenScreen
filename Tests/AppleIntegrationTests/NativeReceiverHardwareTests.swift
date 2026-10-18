import XCTest
import CastCore
@testable import OpenScreen

/// Opt-in: controls a real TV and leaves playback stopped. Never attach pairing material or URLs.
@MainActor
final class NativeReceiverHardwareTests: XCTestCase {
    func testPhysicalTVPlaybackQueueAndFourLiveViews() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let code = environment["OPENSCREEN_TV_PAIRING_CODE"], !code.isEmpty else {
            throw XCTSkip("Physical TV test requires an explicitly supplied pairing code.")
        }
        guard PairingSecret.decode(code) != nil else {
            throw configurationFailure("Physical TV pairing code must contain 32 hexadecimal characters.")
        }
        guard let rawBase = environment["OPENSCREEN_FIXTURE_BASE_URL"],
              let components = URLComponents(string: rawBase),
              components.scheme == "http", components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let host = components.host, isLocalNetworkHost(host), let base = components.url else {
            throw configurationFailure("Provide an HTTP fixture origin on the local network, without credentials, path, query or fragment.")
        }
        let service = environment["OPENSCREEN_TV_SERVICE_NAME"] ?? "OpenScreen TV"
        guard !service.isEmpty, service.utf8.count <= 255 else {
            throw configurationFailure("Physical TV service name must be nonempty and at most 255 bytes.")
        }
        let model = NativeReceiverModel()
        defer { model.cancelPairing(); model.stopDiscovery() }
        model.search()
        try await waitUntil("Bonjour discovery") {
            model.destinations.contains { NativeReceiverModel.name($0) == service }
        }
        let matches = model.destinations.filter { NativeReceiverModel.name($0) == service }
        guard matches.count == 1 else {
            throw configurationFailure("Physical TV service name must identify exactly one discovered receiver.")
        }
        model.selected = matches[0]
        model.code = code
        model.pair()
        try await waitUntil("authenticated receiver status") { model.connected && model.status != nil }
        model.stopDiscovery()
        do {
            let first = base.appendingPathComponent("media/sample.mp4")
            model.send(.load(first, title: "Hardware fixture one"))
            try await waitUntil("MP4 playback") { model.status?.phase == "Playing" }
            let initialPosition = model.status?.position ?? 0
            try await waitUntil("receiver playback time advancement") {
                model.status?.phase == "Playing" && (model.status?.position ?? 0) > initialPosition + 0.5
            }
            model.send(.pause)
            try await waitUntil("pause") { model.status?.phase == "Paused" }
            let firstID = try XCTUnwrap(model.status?.currentID)
            // A distinct exact URL exercises queue identity while serving the same owned file.
            var secondComponents = try XCTUnwrap(URLComponents(url: first, resolvingAgainstBaseURL: false))
            secondComponents.queryItems = [URLQueryItem(name: "hardware", value: "queue-two")]
            let second = try XCTUnwrap(secondComponents.url)
            model.send(.enqueue(second, title: "Hardware fixture two"))
            try await waitUntil("queue insertion") { model.status?.queueCount == 2 }
            model.send(.play)
            try await waitUntil("resume") { model.status?.phase == "Playing" }
            model.send(.next)
            try await waitUntil("queue progression") {
                model.status?.currentTitle == "Hardware fixture two" && model.status?.currentID != firstID
                    && model.status?.phase == "Playing"
            }

            model.send(.pause)
            try await waitUntil("pause before reconnect") { model.status?.phase == "Paused" }
            let reconnectID = try XCTUnwrap(model.status?.currentID)
            let reconnectPosition = try XCTUnwrap(model.status?.position)
            model.cancelPairing()
            XCTAssertNil(model.status)
            model.selected = matches[0]
            model.code = code
            model.pair()
            try await waitUntil("status-first reconnection") {
                model.connected && model.status?.currentID == reconnectID && model.status?.phase == "Paused"
            }
            XCTAssertEqual(model.status?.queueCount, 2)
            XCTAssertEqual(model.status?.position ?? 0, reconnectPosition, accuracy: 0.25)
            model.send(.play)
            try await waitUntil("playback after reconnection") {
                model.status?.phase == "Playing" && (model.status?.position ?? 0) > reconnectPosition + 0.5
            }

            XCTAssertEqual(model.status?.multiviewLimit, 4, "Physical receiver must advertise four-view capability.")
            for index in 0..<4 {
                var live = try XCTUnwrap(URLComponents(url: base.appendingPathComponent("media/live.m3u8"), resolvingAgainstBaseURL: false))
                live.queryItems = [URLQueryItem(name: "hardware", value: "view-\(index)")]
                let url = try XCTUnwrap(live.url)
                model.send(index == 0 ? .load(url, title: "Hardware live 1") : .addView(url, title: "Hardware live \(index + 1)"))
            }
            try await waitUntil("four live views", attempts: 400) {
                model.status?.tiles?.count == 4 && model.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true
            }
            let tiles = try XCTUnwrap(model.status?.tiles)
            XCTAssertEqual(tiles.filter(\.hasAudio).count, 1)
            let focused = try XCTUnwrap(tiles.last?.id)
            model.send(.focusAudio(focused))
            model.send(.expandView(focused))
            try await waitUntil("audio focus and expansion") {
                model.status?.expandedTileID == focused && model.status?.tiles?.filter(\.hasAudio).count == 1
                    && model.status?.tiles?.first(where: \.hasAudio)?.id == focused
            }
            model.send(.restoreGrid)
            try await waitUntil("restored live grid") {
                model.status?.expandedTileID == nil && model.status?.tiles?.count == 4
                    && model.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true
            }
            model.send(.exitMultiview)
            try await waitUntil("exit Multiview") { model.status?.tiles == nil }
            try await stopPlayback(model)
        } catch {
            // Await the receiver's acknowledgement before cancelling the authenticated channel.
            try? await stopPlayback(model)
            throw error
        }
    }

    private func stopPlayback(_ model: NativeReceiverModel) async throws {
        model.send(.stop)
        try await waitUntil("stopped receiver cleanup") { model.status?.phase == "Idle" && model.status?.tiles == nil }
    }

    private func waitUntil(_ stage: String, attempts: Int = 200, _ condition: () -> Bool) async throws {
        for _ in 0..<attempts {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Physical TV did not reach expected state: \(stage).")
        throw NSError(domain: "OpenScreenHardwareTimeout", code: 1)
    }

    private func configurationFailure(_ message: String) -> NSError {
        NSError(domain: "OpenScreenHardwareConfiguration", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func isLocalNetworkHost(_ host: String) -> Bool {
        let name = host.lowercased()
        if name.hasSuffix(".local") { return true }
        if name.hasPrefix("fc") || name.hasPrefix("fd") || name.hasPrefix("fe80:") {
            return name.contains(":")
        }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168) || (octets[0] == 169 && octets[1] == 254)
    }
}
