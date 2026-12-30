import Foundation

/// Parsed metadata from Roku ECP `/query/device-info`.
/// Redacts `serialNumber` in `description` and `debugDescription`.
public struct RokuDeviceInfo: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let udn: String
    public let friendlyDeviceName: String?
    public let userDeviceName: String?
    public let defaultDeviceName: String?
    public let modelName: String?
    public let modelNumber: String?
    public let serialNumber: String?
    public let softwareVersion: String?
    public let powerMode: String?
    public let supportsFindRemote: Bool

    public var displayName: String {
        for candidate in [userDeviceName, friendlyDeviceName, defaultDeviceName, modelName] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return "Roku"
    }

    public init(
        udn: String,
        friendlyDeviceName: String? = nil,
        userDeviceName: String? = nil,
        defaultDeviceName: String? = nil,
        modelName: String? = nil,
        modelNumber: String? = nil,
        serialNumber: String? = nil,
        softwareVersion: String? = nil,
        powerMode: String? = nil,
        supportsFindRemote: Bool = false
    ) {
        self.udn = udn
        self.friendlyDeviceName = friendlyDeviceName
        self.userDeviceName = userDeviceName
        self.defaultDeviceName = defaultDeviceName
        self.modelName = modelName
        self.modelNumber = modelNumber
        self.serialNumber = serialNumber
        self.softwareVersion = softwareVersion
        self.powerMode = powerMode
        self.supportsFindRemote = supportsFindRemote
    }

    public var description: String {
        let serialTag = serialNumber == nil ? "none" : "<redacted>"
        return "RokuDeviceInfo(name: \(displayName), model: \(modelName ?? "unknown"), software: \(softwareVersion ?? "unknown"), power: \(powerMode ?? "unknown"), serial: \(serialTag))"
    }

    public var debugDescription: String { description }
}

/// Supported Roku ECP `/keypress/<key>` remote actions.
public enum RokuKeypress: String, Equatable, Codable, Sendable, CaseIterable {
    case play = "Play"
    case pause = "Pause"
    case back = "Back"
    case fwd = "Fwd"
    case rev = "Rev"
    case home = "Home"
    case select = "Select"
    case up = "Up"
    case down = "Down"
    case left = "Left"
    case right = "Right"
    case info = "Info"
    case instantReplay = "InstantReplay"
    case volumeUp = "VolumeUp"
    case volumeDown = "VolumeDown"
    case volumeMute = "VolumeMute"
}

/// Typed errors returned by `RokuECPProtocol`.
public enum RokuECPError: Error, Equatable, Sendable {
    case unsafeDeviceBaseURL
    case payloadTooLarge
    case xxeOrDoctypeRejected
    case malformedXML
    case missingRequiredField(String)
    case invalidChannelID
    case privateMediaBlocked
    case unsupportedMediaURL
    case unsupportedSubtitleURL
    case invalidParameters
}

/// Pure Swift 6 Roku External Control Protocol (ECP) parser and request builder.
public enum RokuECPProtocol {
    public static let defaultPort = 8060
    public static let playOnRokuChannelID = "15985"
    public static let maxXMLBytes = 128 * 1024
    public static let maxElementDepth = 16
    public static let maxTitleBytes = 512

    // MARK: - Device Info

    public static func deviceInfoURL(baseURL: URL) throws -> URL {
        try buildEndpointURL(baseURL: baseURL, path: "/query/device-info", queryItems: nil)
    }

    /// Parses Roku `/query/device-info` XML with strict XXE / `DOCTYPE` / `ENTITY` rejection.
    public static func parseDeviceInfo(xml: String) throws -> RokuDeviceInfo {
        guard !xml.isEmpty, xml.utf8.count <= maxXMLBytes else {
            throw xml.isEmpty ? RokuECPError.malformedXML : RokuECPError.payloadTooLarge
        }

        // Strict XXE / DTD rejection before parsing.
        let lowered = xml.lowercased()
        if lowered.contains("<!doctype") || lowered.contains("<!entity") {
            throw RokuECPError.xxeOrDoctypeRejected
        }

        let fields = try parseFlatDeviceInfoXML(xml)
        guard let udn = fields["udn"], !udn.isEmpty else {
            throw RokuECPError.missingRequiredField("udn")
        }

        let supportsFindRemote = fields["supports-find-remote"]?.lowercased() == "true"

        return RokuDeviceInfo(
            udn: udn,
            friendlyDeviceName: fields["friendly-device-name"],
            userDeviceName: fields["user-device-name"],
            defaultDeviceName: fields["default-device-name"],
            modelName: fields["model-name"],
            modelNumber: fields["model-number"],
            serialNumber: fields["serial-number"],
            softwareVersion: fields["software-version"],
            powerMode: fields["power-mode"],
            supportsFindRemote: supportsFindRemote
        )
    }

    // MARK: - Channel Launch & PlayOnRoku

    /// Builds a Roku `/launch/<channelID>` deep-link URL with validated local base URL and channel ID.
    public static func launchURL(
        baseURL: URL,
        channelID: String,
        parameters: [(String, String)] = []
    ) throws -> URL {
        guard isValidChannelID(channelID) else {
            throw RokuECPError.invalidChannelID
        }
        var queryItems: [URLQueryItem] = []
        queryItems.reserveCapacity(parameters.count)
        for (name, value) in parameters {
            guard !name.isEmpty, !containsControlCharacters(name), !containsControlCharacters(value) else {
                throw RokuECPError.invalidParameters
            }
            queryItems.append(URLQueryItem(name: name, value: value))
        }
        return try buildEndpointURL(
            baseURL: baseURL,
            path: "/launch/\(channelID)",
            queryItems: queryItems.isEmpty ? nil : queryItems
        )
    }

    /// Builds a PlayOnRoku (`/launch/15985`) media launch URL with strict URL, subtitle,
    /// and private-media guards.
    ///
    /// Rejects `candidate.isPrivate == true` so private sources are never exported over unauthenticated LAN ECP.
    public static func playOnRokuURL(
        baseURL: URL,
        candidate: MediaCandidate,
        subtitle: SubtitleTrack? = nil
    ) throws -> URL {
        guard !candidate.isPrivate else {
            throw RokuECPError.privateMediaBlocked
        }
        guard SafeURL.isNetworkMedia(candidate.url) else {
            throw RokuECPError.unsupportedMediaURL
        }
        if let subtitle, !SafeURL.isNetworkMedia(subtitle.url) {
            throw RokuECPError.unsupportedSubtitleURL
        }

        let safeTitle = truncateUTF8(
            candidate.title.trimmingCharacters(in: .whitespacesAndNewlines),
            maxBytes: maxTitleBytes
        )
        let videoFormat = rokuVideoFormat(for: candidate.kind)

        var params: [(String, String)] = [
            ("t", "v"),
            ("u", candidate.url.absoluteString),
            ("videoName", safeTitle.isEmpty ? "OpenScreen Video" : safeTitle),
            ("videoFormat", videoFormat)
        ]
        if let subtitle {
            params.append(("srt", subtitle.url.absoluteString))
        }

        return try launchURL(
            baseURL: baseURL,
            channelID: playOnRokuChannelID,
            parameters: params
        )
    }

    // MARK: - Remote Keypress

    /// Builds a Roku `/keypress/<key>` POST target URL.
    public static func keypressURL(baseURL: URL, key: RokuKeypress) throws -> URL {
        try buildEndpointURL(baseURL: baseURL, path: "/keypress/\(key.rawValue)", queryItems: nil)
    }

    // MARK: - Helpers

    public static func rokuVideoFormat(for kind: MediaKind) -> String {
        switch kind {
        case .hls: return "hls"
        case .progressive: return "mp4"
        case .dash: return "dash"
        case .unknown: return "mp4"
        }
    }

    private static func buildEndpointURL(
        baseURL: URL,
        path: String,
        queryItems: [URLQueryItem]?
    ) throws -> URL {
        guard ExternalReceiverDiscovery.isAllowedLocalNetworkURL(baseURL),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RokuECPError.unsafeDeviceBaseURL
        }
        components.path = path
        components.queryItems = queryItems
        components.fragment = nil
        guard let url = components.url else {
            throw RokuECPError.unsafeDeviceBaseURL
        }
        return url
    }

    private static func isValidChannelID(_ channelID: String) -> Bool {
        guard !channelID.isEmpty, channelID.utf8.count <= 32 else { return false }
        return channelID.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
                || scalar == "_" || scalar == "-"
        }
    }

    private static func containsControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var out = ""
        var used = 0
        for scalar in text.unicodeScalars {
            let size = scalar.utf8.count
            if used + size > maxBytes { break }
            out.unicodeScalars.append(scalar)
            used += size
        }
        return out
    }

    /// Bounded, dependency-free XML parser tailored for Roku `<device-info>` documents.
    private static func parseFlatDeviceInfoXML(_ xml: String) throws -> [String: String] {
        var cursor = xml.startIndex
        let end = xml.endIndex
        var stack: [String] = []
        var sawDeviceInfoRoot = false
        var fields: [String: String] = [:]
        var currentText = ""

        while cursor < end {
            if xml[cursor] == "<" {
                let textChunk = currentText
                currentText = ""

                let next = xml.index(after: cursor)
                guard next < end else { throw RokuECPError.malformedXML }

                // Processing instruction: <?xml ...?>
                if xml[next] == "?" {
                    guard let closeRange = xml[next..<end].range(of: "?>") else {
                        throw RokuECPError.malformedXML
                    }
                    cursor = closeRange.upperBound
                    continue
                }

                // Comment or declaration: <!-- ... -->
                if xml[next] == "!" {
                    if xml[next..<end].hasPrefix("!--") {
                        guard let closeRange = xml[next..<end].range(of: "-->") else {
                            throw RokuECPError.malformedXML
                        }
                        cursor = closeRange.upperBound
                        continue
                    }
                    throw RokuECPError.xxeOrDoctypeRejected
                }

                guard let closeBracket = xml[next..<end].firstIndex(of: ">") else {
                    throw RokuECPError.malformedXML
                }

                let rawTag = xml[next..<closeBracket].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawTag.isEmpty else { throw RokuECPError.malformedXML }

                if rawTag.hasPrefix("/") {
                    let closingName = String(rawTag.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased()
                    guard let openName = stack.popLast(), openName == closingName else {
                        throw RokuECPError.malformedXML
                    }
                    if stack.count == 1 && stack[0] == "device-info" {
                        let decoded = try decodeXMLEntities(textChunk).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !decoded.isEmpty {
                            fields[closingName] = decoded
                        }
                    }
                } else {
                    let isSelfClosing = rawTag.hasSuffix("/")
                    let tagBody = isSelfClosing ? String(rawTag.dropLast()) : rawTag
                    let tagName = tagBody
                        .split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
                        .first
                        .map { String($0).lowercased() } ?? ""
                    guard !tagName.isEmpty else { throw RokuECPError.malformedXML }

                    if stack.isEmpty {
                        guard tagName == "device-info" else {
                            throw RokuECPError.malformedXML
                        }
                        sawDeviceInfoRoot = true
                    }

                    if !isSelfClosing {
                        guard stack.count < maxElementDepth else {
                            throw RokuECPError.malformedXML
                        }
                        stack.append(tagName)
                    }
                }

                cursor = xml.index(after: closeBracket)
            } else {
                currentText.append(xml[cursor])
                cursor = xml.index(after: cursor)
            }
        }

        guard sawDeviceInfoRoot, stack.isEmpty else {
            throw RokuECPError.malformedXML
        }
        return fields
    }

    private static func decodeXMLEntities(_ input: String) throws -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.count)
        var cursor = input.startIndex
        let end = input.endIndex

        while cursor < end {
            if input[cursor] == "&" {
                guard let semi = input[cursor..<end].firstIndex(of: ";") else {
                    throw RokuECPError.malformedXML
                }
                let entity = String(input[input.index(after: cursor)..<semi])
                switch entity {
                case "amp": output.append("&")
                case "lt": output.append("<")
                case "gt": output.append(">")
                case "quot": output.append("\"")
                case "apos": output.append("'")
                default:
                    if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                        let hex = String(entity.dropFirst(2))
                        guard let codePoint = UInt32(hex, radix: 16),
                              let scalar = UnicodeScalar(codePoint) else {
                            throw RokuECPError.malformedXML
                        }
                        output.unicodeScalars.append(scalar)
                    } else if entity.hasPrefix("#") {
                        let dec = String(entity.dropFirst(1))
                        guard let codePoint = UInt32(dec, radix: 10),
                              let scalar = UnicodeScalar(codePoint) else {
                            throw RokuECPError.malformedXML
                        }
                        output.unicodeScalars.append(scalar)
                    } else {
                        // Reject unknown custom entities (defense against entity expansion).
                        throw RokuECPError.xxeOrDoctypeRejected
                    }
                }
                cursor = input.index(after: semi)
            } else {
                output.append(input[cursor])
                cursor = input.index(after: cursor)
            }
        }
        return output
    }
}
