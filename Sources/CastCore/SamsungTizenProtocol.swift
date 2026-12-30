import Foundation

/// Parsed metadata from Samsung Tizen REST `/api/v2/`.
/// Redacts `wifiMac` in `description` and `debugDescription`.
public struct SamsungDeviceDescriptor: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: String
    public let name: String
    public let modelName: String?
    public let os: String?
    public let firmwareVersion: String?
    public let networkType: String?
    public let tokenAuthSupport: Bool
    public let powerState: String?
    public let wifiMac: String?

    public init(
        id: String,
        name: String,
        modelName: String? = nil,
        os: String? = nil,
        firmwareVersion: String? = nil,
        networkType: String? = nil,
        tokenAuthSupport: Bool = true,
        powerState: String? = nil,
        wifiMac: String? = nil
    ) {
        self.id = id
        self.name = name
        self.modelName = modelName
        self.os = os
        self.firmwareVersion = firmwareVersion
        self.networkType = networkType
        self.tokenAuthSupport = tokenAuthSupport
        self.powerState = powerState
        self.wifiMac = wifiMac
    }

    public var description: String {
        let macTag = wifiMac == nil ? "none" : "<redacted>"
        return "SamsungDeviceDescriptor(name: \(name), model: \(modelName ?? "unknown"), os: \(os ?? "unknown"), tokenAuth: \(tokenAuthSupport), mac: \(macTag))"
    }

    public var debugDescription: String { description }
}

/// Persisted pairing token issued by a Samsung Tizen TV over `wss://`.
/// Secret token material is always redacted in `description` and `debugDescription`.
public struct SamsungPairingToken: Equatable, Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let tvID: String
    public let token: String
    public let issuedAt: Date

    public init(tvID: String, token: String, issuedAt: Date = Date()) {
        self.tvID = tvID
        self.token = token
        self.issuedAt = issuedAt
    }

    public var description: String {
        "SamsungPairingToken(tvID: \(tvID), token: <redacted>)"
    }

    public var debugDescription: String { description }
}

/// Transport security boundary for Samsung Tizen WebSocket connections.
/// Defaults to TLS (`wss://` port 8002); legacy cleartext `ws://` port 8001 requires explicit opt-in.
public enum SamsungTransportSecurity: Equatable, Sendable {
    case tls
    case legacyInsecureOptIn

    public var webSocketScheme: String {
        switch self {
        case .tls: return "wss"
        case .legacyInsecureOptIn: return "ws"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .tls: return SamsungTizenProtocol.secureWebSocketPort
        case .legacyInsecureOptIn: return SamsungTizenProtocol.legacyWebSocketPort
        }
    }
}

/// Typed errors returned by `SamsungTizenProtocol`.
public enum SamsungTizenError: Error, Equatable, Sendable {
    case unsafeDeviceHost
    case invalidPort
    case payloadTooLarge
    case malformedDescriptor
    case invalidAppName
    case invalidToken
    case insecureTransportNotAllowed
    case privateMediaBlocked
    case unsupportedMediaURL
    case invalidMediaMetadata
}

/// Pure Swift 6 Samsung SmartView / Tizen REST & WebSocket protocol engine.
public enum SamsungTizenProtocol {
    public static let restPort = 8001
    public static let secureWebSocketPort = 8002
    public static let legacyWebSocketPort = 8001
    public static let maxDescriptorBytes = 64 * 1024
    public static let maxAppNameBytes = 128
    public static let maxTokenBytes = 256
    public static let maxTitleBytes = 512

    // MARK: - REST Descriptor (`/api/v2/`)

    /// Builds a validated local-network Samsung `/api/v2/` REST descriptor URL.
    public static func deviceDescriptorURL(
        host: String,
        port: Int = restPort,
        useTLS: Bool = false
    ) throws -> URL {
        guard ExternalReceiverDiscovery.isLocalNetworkHost(host) else {
            throw SamsungTizenError.unsafeDeviceHost
        }
        guard (1...65535).contains(port) else {
            throw SamsungTizenError.invalidPort
        }
        let scheme = useTLS ? "https" : "http"
        let formattedHost = ExternalReceiverDiscovery.formatHostForURL(host)
        guard let url = URL(string: "\(scheme)://\(formattedHost):\(port)/api/v2/") else {
            throw SamsungTizenError.unsafeDeviceHost
        }
        return url
    }

    /// Parses a Samsung `/api/v2/` JSON device descriptor payload.
    public static func parseDeviceDescriptor(_ data: Data) throws -> SamsungDeviceDescriptor {
        guard !data.isEmpty else {
            throw SamsungTizenError.malformedDescriptor
        }
        guard data.count <= maxDescriptorBytes else {
            throw SamsungTizenError.payloadTooLarge
        }

        let raw: RawDescriptorPayload
        do {
            raw = try JSONDecoder().decode(RawDescriptorPayload.self, from: data)
        } catch {
            throw SamsungTizenError.malformedDescriptor
        }

        let resolvedID = (raw.id ?? raw.device?.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (raw.name ?? raw.device?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedID.isEmpty, !resolvedName.isEmpty else {
            throw SamsungTizenError.malformedDescriptor
        }

        return SamsungDeviceDescriptor(
            id: resolvedID,
            name: resolvedName,
            modelName: raw.device?.modelName,
            os: raw.device?.os,
            firmwareVersion: raw.device?.firmwareVersion,
            networkType: raw.device?.networkType,
            tokenAuthSupport: raw.device?.tokenAuthSupport?.boolValue ?? false,
            powerState: raw.device?.powerState,
            wifiMac: raw.device?.wifiMac
        )
    }

    // MARK: - WebSocket Pairing & Envelopes

    /// Builds a Samsung SmartView WebSocket endpoint (`/api/v2/channels/samsung.remote.control`)
    /// using `wss://` port 8002 by default and base64-encoding the client `appName`.
    public static func remoteWebSocketURL(
        host: String,
        appName: String,
        token: SamsungPairingToken? = nil,
        security: SamsungTransportSecurity = .tls,
        port: Int? = nil
    ) throws -> URL {
        guard ExternalReceiverDiscovery.isLocalNetworkHost(host) else {
            throw SamsungTizenError.unsafeDeviceHost
        }
        let resolvedPort = port ?? security.defaultPort
        guard (1...65535).contains(resolvedPort) else {
            throw SamsungTizenError.invalidPort
        }

        let encodedAppName = try encodeAppName(appName)
        let formattedHost = ExternalReceiverDiscovery.formatHostForURL(host)

        guard var components = URLComponents(
            string: "\(security.webSocketScheme)://\(formattedHost):\(resolvedPort)/api/v2/channels/samsung.remote.control"
        ) else {
            throw SamsungTizenError.unsafeDeviceHost
        }

        var queryItems = [URLQueryItem(name: "name", value: encodedAppName)]
        if let token {
            try validateToken(token.token)
            queryItems.append(URLQueryItem(name: "token", value: token.token))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw SamsungTizenError.unsafeDeviceHost
        }
        return url
    }

    /// Builds a `ms.channel.connect` JSON envelope carrying the base64-encoded app name and optional token.
    public static func buildConnectEnvelope(
        appName: String,
        token: SamsungPairingToken? = nil
    ) throws -> Data {
        let encodedAppName = try encodeAppName(appName)
        var params = ConnectParams(name: encodedAppName, token: nil)
        if let token {
            try validateToken(token.token)
            params = ConnectParams(name: encodedAppName, token: token.token)
        }
        let envelope = ConnectEnvelope(method: "ms.channel.connect", params: params)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    /// Builds a `ms.channel.emit` media launch JSON payload with strict URL, MIME type,
    /// private-media, and TLS (`wss://`) enforcement.
    public static func buildMediaLaunchPayload(
        candidate: MediaCandidate,
        security: SamsungTransportSecurity = .tls,
        eventName: String = "openscreen.media.load"
    ) throws -> Data {
        guard security == .tls else {
            throw SamsungTizenError.insecureTransportNotAllowed
        }
        guard !candidate.isPrivate else {
            throw SamsungTizenError.privateMediaBlocked
        }
        guard SafeURL.isNetworkMedia(candidate.url) else {
            throw SamsungTizenError.unsupportedMediaURL
        }
        let trimmedEvent = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEvent.isEmpty, trimmedEvent.utf8.count <= 128, !containsControlCharacters(trimmedEvent) else {
            throw SamsungTizenError.invalidMediaMetadata
        }

        let cleanTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty,
              cleanTitle.utf8.count <= maxTitleBytes,
              !containsControlCharacters(cleanTitle) else {
            throw SamsungTizenError.invalidMediaMetadata
        }

        let payload = EmitMediaEnvelope(
            method: "ms.channel.emit",
            params: EmitMediaParams(
                data: EmitMediaData(
                    kind: candidate.kind.rawValue,
                    mimeType: mimeType(for: candidate.kind),
                    title: cleanTitle,
                    url: candidate.url.absoluteString
                ),
                event: trimmedEvent,
                to: "host"
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(payload)
    }

    /// Returns the MIME type for a `MediaKind` used in Samsung Tizen launch payloads.
    public static func mimeType(for kind: MediaKind) -> String {
        switch kind {
        case .hls: return "application/vnd.apple.mpegurl"
        case .progressive: return "video/mp4"
        case .dash: return "application/dash+xml"
        case .unknown: return "application/octet-stream"
        }
    }

    // MARK: - Helpers

    private static func encodeAppName(_ appName: String) throws -> String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= maxAppNameBytes,
              !containsControlCharacters(trimmed) else {
            throw SamsungTizenError.invalidAppName
        }
        return Data(trimmed.utf8).base64EncodedString()
    }

    private static func validateToken(_ token: String) throws {
        guard !token.isEmpty,
              token.utf8.count <= maxTokenBytes,
              !token.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else {
            throw SamsungTizenError.invalidToken
        }
    }

    private static func containsControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    // MARK: - Internal Codable Wire Models

    private enum FlexibleBool: Decodable {
        case bool(Bool)
        case string(String)

        var boolValue: Bool {
            switch self {
            case .bool(let value): return value
            case .string(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
            }
        }

        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let b = try? single.decode(Bool.self) {
                self = .bool(b)
            } else if let s = try? single.decode(String.self) {
                self = .string(s)
            } else {
                throw DecodingError.typeMismatch(
                    Bool.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected Bool or String")
                )
            }
        }
    }

    private struct RawDescriptorPayload: Decodable {
        let id: String?
        let name: String?
        let device: RawDeviceObject?
    }

    private struct RawDeviceObject: Decodable {
        let id: String?
        let name: String?
        let modelName: String?
        let os: String?
        let firmwareVersion: String?
        let networkType: String?
        let tokenAuthSupport: FlexibleBool?
        let powerState: String?
        let wifiMac: String?

        enum CodingKeys: String, CodingKey {
            case id
            case name
            case modelName
            case os = "OS"
            case firmwareVersion = "FirmwareVersion"
            case networkType
            case tokenAuthSupport = "TokenAuthSupport"
            case powerState = "PowerState"
            case wifiMac
        }
    }

    private struct ConnectEnvelope: Encodable {
        let method: String
        let params: ConnectParams
    }

    private struct ConnectParams: Encodable {
        let name: String
        let token: String?
    }

    private struct EmitMediaEnvelope: Encodable {
        let method: String
        let params: EmitMediaParams
    }

    private struct EmitMediaParams: Encodable {
        let data: EmitMediaData
        let event: String
        let to: String
    }

    private struct EmitMediaData: Encodable {
        let kind: String
        let mimeType: String
        let title: String
        let url: String
    }
}
