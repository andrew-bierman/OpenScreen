import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Supported external LAN receiver protocol families discovered via SSDP/DIAL.
public enum ExternalReceiverProtocolFamily: String, Equatable, Codable, Sendable, CaseIterable {
    case rokuECP
    case dial
    case samsungTizen
}

/// Standard SSDP `ST` search targets supported by OpenScreen external receiver discovery.
public enum SSDPSearchTarget: String, Equatable, Codable, Sendable, CaseIterable {
    case rokuECP = "roku:ecp"
    case dial = "urn:dial-multiscreen-org:service:dial:1"
    case samsungRemote = "urn:samsung.com:device:RemoteControlReceiver:1"
    case all = "ssdp:all"
}

/// Typed validation and parsing errors for SSDP/DIAL discovery.
public enum ExternalReceiverDiscoveryError: Error, Equatable, Sendable {
    case invalidMX
    case payloadTooLarge
    case malformedResponse
    case missingLocation
    case unsafeLocationURL
    case unsafeApplicationURL
    case tooManyHeaders
}

/// Parsed SSDP discovery response with validated local-network location URLs.
public struct SSDPResponse: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let location: URL
    public let searchTarget: String
    public let uniqueServiceName: String
    public let server: String?
    public let cacheControlMaxAge: Int?
    public let applicationURL: URL?
    public let headers: [String: String]

    public init(
        location: URL,
        searchTarget: String,
        uniqueServiceName: String,
        server: String? = nil,
        cacheControlMaxAge: Int? = nil,
        applicationURL: URL? = nil,
        headers: [String: String] = [:]
    ) {
        self.location = location
        self.searchTarget = searchTarget
        self.uniqueServiceName = uniqueServiceName
        self.server = server
        self.cacheControlMaxAge = cacheControlMaxAge
        self.applicationURL = applicationURL
        self.headers = headers
    }

    public var description: String {
        "SSDPResponse(location: \(SafeURL.display(location)), st: \(searchTarget), server: \(server ?? "unknown"))"
    }

    public var debugDescription: String { description }
}

/// Unified external receiver descriptor with privacy-redacted string descriptions.
public struct ExternalReceiverDevice: Identifiable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: String
    public let family: ExternalReceiverProtocolFamily
    public let friendlyName: String
    public let host: String
    public let port: Int
    public let locationURL: URL
    public let applicationURL: URL?
    public let modelName: String?
    public let usn: String?

    public init(
        id: String,
        family: ExternalReceiverProtocolFamily,
        friendlyName: String,
        host: String,
        port: Int,
        locationURL: URL,
        applicationURL: URL? = nil,
        modelName: String? = nil,
        usn: String? = nil
    ) {
        self.id = id
        self.family = family
        self.friendlyName = friendlyName
        self.host = host
        self.port = port
        self.locationURL = locationURL
        self.applicationURL = applicationURL
        self.modelName = modelName
        self.usn = usn
    }

    public var description: String {
        "ExternalReceiverDevice(family: \(family.rawValue), name: \(friendlyName), endpoint: \(SafeURL.display(locationURL)), model: \(modelName ?? "unknown"))"
    }

    public var debugDescription: String { description }
}

/// SSDP `M-SEARCH` builder, bounded response parser, DIAL `Application-URL` extractor,
/// and strict local-network SSRF guard for external receivers.
public enum ExternalReceiverDiscovery {
    public static let multicastHost = "239.255.255.250"
    public static let multicastPort = 1900
    public static let maxResponseBytes = 16 * 1024
    public static let maxHeaderCount = 64
    public static let maxHeaderLineBytes = 2048
    public static let maxLocationURLBytes = 2048

    // MARK: - M-SEARCH Request Builder

    /// Builds a standards-compliant CRLF-delimited SSDP `M-SEARCH` datagram payload.
    public static func buildMSearchRequest(
        target: SSDPSearchTarget = .all,
        mxSeconds: Int = 2
    ) throws -> String {
        guard (1...5).contains(mxSeconds) else {
            throw ExternalReceiverDiscoveryError.invalidMX
        }
        return [
            "M-SEARCH * HTTP/1.1",
            "HOST: \(multicastHost):\(multicastPort)",
            "MAN: \"ssdp:discover\"",
            "MX: \(mxSeconds)",
            "ST: \(target.rawValue)",
            "",
            ""
        ].joined(separator: "\r\n")
    }

    // MARK: - SSDP & DIAL Parsing

    /// Parses an HTTP-like SSDP response with strict byte, header-count, and local-network URL guards.
    public static func parseSSDPResponse(_ raw: String) throws -> SSDPResponse {
        guard raw.utf8.count <= maxResponseBytes else {
            throw ExternalReceiverDiscoveryError.payloadTooLarge
        }

        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        guard let statusLine = lines.first?.trimmingCharacters(in: .whitespaces), !statusLine.isEmpty else {
            throw ExternalReceiverDiscoveryError.malformedResponse
        }

        let upperStatus = statusLine.uppercased()
        let isValidStartLine = upperStatus.hasPrefix("HTTP/1.1 200")
            || upperStatus.hasPrefix("HTTP/1.0 200")
            || upperStatus.hasPrefix("NOTIFY * HTTP/1.1")
        guard isValidStartLine else {
            throw ExternalReceiverDiscoveryError.malformedResponse
        }

        var headers: [String: String] = [:]
        headers.reserveCapacity(16)
        var parsedHeaders = 0

        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                break
            }
            guard line.utf8.count <= maxHeaderLineBytes else {
                throw ExternalReceiverDiscoveryError.malformedResponse
            }
            parsedHeaders += 1
            guard parsedHeaders <= maxHeaderCount else {
                throw ExternalReceiverDiscoveryError.tooManyHeaders
            }
            guard let colonIndex = line.firstIndex(of: ":") else {
                throw ExternalReceiverDiscoveryError.malformedResponse
            }
            let name = line[..<colonIndex]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = line[line.index(after: colonIndex)...]
                .trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !containsControlCharacters(name), !containsControlCharacters(value) else {
                throw ExternalReceiverDiscoveryError.malformedResponse
            }
            if headers[name] == nil {
                headers[name] = value
            }
        }

        guard let locationString = headers["location"], !locationString.isEmpty else {
            throw ExternalReceiverDiscoveryError.missingLocation
        }
        guard let locationURL = URL(string: locationString),
              isAllowedLocalNetworkURL(locationURL) else {
            throw ExternalReceiverDiscoveryError.unsafeLocationURL
        }

        let applicationURL = try parseDIALApplicationURL(fromHeaders: headers)
        let searchTarget = headers["st"] ?? headers["nt"] ?? ""
        let usn = headers["usn"] ?? ""
        let server = headers["server"]
        let maxAge = headers["cache-control"].flatMap(parseCacheControlMaxAge)

        return SSDPResponse(
            location: locationURL,
            searchTarget: searchTarget,
            uniqueServiceName: usn,
            server: server,
            cacheControlMaxAge: maxAge,
            applicationURL: applicationURL,
            headers: headers
        )
    }

    /// Extracts and validates the DIAL `Application-URL` header from HTTP response headers.
    public static func parseDIALApplicationURL(fromHeaders headers: [String: String]) throws -> URL? {
        var rawValue: String?
        for (key, value) in headers {
            if key.caseInsensitiveCompare("application-url") == .orderedSame {
                rawValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        guard let rawValue, !rawValue.isEmpty else { return nil }
        guard let url = URL(string: rawValue), isAllowedLocalNetworkURL(url) else {
            throw ExternalReceiverDiscoveryError.unsafeApplicationURL
        }
        return url
    }

    /// Infers the receiver protocol family from SSDP `ST`, `USN`, `SERVER`, and `Application-URL` headers.
    public static func inferFamily(from response: SSDPResponse) -> ExternalReceiverProtocolFamily? {
        let st = response.searchTarget.lowercased()
        let usn = response.uniqueServiceName.lowercased()
        let server = (response.server ?? "").lowercased()

        if st.contains("roku:ecp") || usn.contains("roku:ecp") || server.contains("roku") {
            return .rokuECP
        }
        if st.contains("samsung") || usn.contains("samsung") || server.contains("samsung") || server.contains("tizen") {
            return .samsungTizen
        }
        if st.contains("dial-multiscreen-org") || usn.contains("dial-multiscreen-org") || response.applicationURL != nil {
            return .dial
        }
        return nil
    }

    /// Builds a unified `ExternalReceiverDevice` from a validated `SSDPResponse`.
    public static func makeDevice(
        from response: SSDPResponse,
        friendlyName: String? = nil,
        modelName: String? = nil
    ) -> ExternalReceiverDevice? {
        guard let family = inferFamily(from: response),
              let host = normalizedHost(response.location) else {
            return nil
        }
        let defaultPort = (response.location.scheme?.lowercased() == "https") ? 443 : 80
        let port = response.location.port ?? defaultPort
        let id = response.uniqueServiceName.isEmpty
            ? "\(family.rawValue)://\(host):\(port)"
            : response.uniqueServiceName
        let defaultName: String
        switch family {
        case .rokuECP: defaultName = "Roku (\(host))"
        case .samsungTizen: defaultName = "Samsung TV (\(host))"
        case .dial: defaultName = "DIAL Receiver (\(host))"
        }
        return ExternalReceiverDevice(
            id: id,
            family: family,
            friendlyName: friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? friendlyName!.trimmingCharacters(in: .whitespacesAndNewlines)
                : defaultName,
            host: host,
            port: port,
            locationURL: response.location,
            applicationURL: response.applicationURL,
            modelName: modelName,
            usn: response.uniqueServiceName.isEmpty ? nil : response.uniqueServiceName
        )
    }

    // MARK: - Strict Local-Network SSRF Validation

    /// Returns `true` only when `url` is an `http`/`https` URL without embedded credentials
    /// whose host is a strict RFC 1918, IPv4 link-local (excluding cloud metadata),
    /// IPv6 link-local (`fe80::/10`), or IPv6 ULA (`fc00::/7`) numeric literal.
    public static func isAllowedLocalNetworkURL(_ url: URL) -> Bool {
        guard SafeURL.isNetworkMedia(url),
              url.absoluteString.utf8.count <= maxLocationURLBytes,
              let host = normalizedHost(url) else {
            return false
        }
        return isLocalNetworkHost(host)
    }

    /// Strict local-network numeric host validation rejecting public IPs, DNS names, loopback,
    /// unspecified, multicast, broadcast, and cloud metadata (`169.254.169.254`, `169.254.170.2`).
    public static func isLocalNetworkHost(_ host: String) -> Bool {
        var bare = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !bare.isEmpty else { return false }
        if bare.hasPrefix("["), bare.hasSuffix("]") {
            bare = String(bare.dropFirst().dropLast())
        }
        guard !bare.isEmpty else { return false }

        if bare.contains(":") {
            return isLocalNetworkIPv6(bare)
        }
        return isLocalNetworkIPv4(bare)
    }

    /// Formats a validated host for URL authority insertion (wrapping raw IPv6 literals in brackets).
    public static func formatHostForURL(_ host: String) -> String {
        var bare = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if bare.hasPrefix("["), bare.hasSuffix("]") {
            bare = String(bare.dropFirst().dropLast())
        }
        return bare.contains(":") ? "[\(bare)]" : bare
    }

    private static func normalizedHost(_ url: URL) -> String? {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        return host.isEmpty ? nil : host
    }

    private static func isLocalNetworkIPv4(_ text: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, text, &addr) == 1 else { return false }
        let value = UInt32(bigEndian: addr.s_addr)
        let a = UInt8((value >> 24) & 0xFF)
        let b = UInt8((value >> 16) & 0xFF)
        let c = UInt8((value >> 8) & 0xFF)
        let d = UInt8(value & 0xFF)
        return isAllowedLocalIPv4Octets(a, b, c, d)
    }

    private static func isAllowedLocalIPv4Octets(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        switch (a, b) {
        case (10, _):
            return true // RFC 1918 10.0.0.0/8
        case (172, 16...31):
            return true // RFC 1918 172.16.0.0/12
        case (192, 168):
            return true // RFC 1918 192.168.0.0/16
        case (169, 254):
            // RFC 3927 IPv4 link-local (169.254.1.0 - 169.254.254.255), excluding cloud metadata SSRF endpoints.
            guard c >= 1 && c <= 254 else { return false }
            if c == 169 && d == 254 { return false } // AWS/GCP/Azure IMDS
            if c == 170 && d == 2 { return false }   // ECS task metadata
            return true
        default:
            return false
        }
    }

    private static func isLocalNetworkIPv6(_ text: String) -> Bool {
        let parts = text.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        let bare = String(parts[0])
        if parts.count == 2 {
            let zone = parts[1]
            guard !zone.isEmpty, zone.utf8.count <= 32,
                  zone.unicodeScalars.allSatisfy({
                      ($0.value >= 48 && $0.value <= 57)
                          || ($0.value >= 65 && $0.value <= 90)
                          || ($0.value >= 97 && $0.value <= 122)
                          || $0 == "-" || $0 == "_"
                  }) else {
                return false
            }
        }

        var addr = in6_addr()
        guard inet_pton(AF_INET6, bare, &addr) == 1 else { return false }
        return withUnsafeBytes(of: &addr) { bytes in
            guard bytes.count == 16 else { return false }
            // Reject unspecified (::) and loopback (::1)
            let isLeadingZero = (0..<15).allSatisfy { bytes[$0] == 0 }
            if isLeadingZero && (bytes[15] == 0 || bytes[15] == 1) {
                return false
            }
            // Check IPv4-mapped IPv6 (::ffff:a.b.c.d)
            let isIPv4Mapped = (0..<10).allSatisfy { bytes[$0] == 0 }
                && bytes[10] == 0xFF && bytes[11] == 0xFF
            if isIPv4Mapped {
                return isAllowedLocalIPv4Octets(bytes[12], bytes[13], bytes[14], bytes[15])
            }
            // Link-local fe80::/10
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
                return true
            }
            // Unique Local Address fc00::/7 (fc00:: - fdff::)
            if (bytes[0] & 0xFE) == 0xFC {
                return true
            }
            return false
        }
    }

    private static func parseCacheControlMaxAge(_ value: String) -> Int? {
        for directive in value.split(separator: ",") {
            let trimmed = directive.trimmingCharacters(in: .whitespaces).lowercased()
            if trimmed.hasPrefix("max-age=") {
                let rawNumber = trimmed.dropFirst("max-age=".count)
                if let seconds = Int(rawNumber), seconds >= 0 {
                    return seconds
                }
            }
        }
        return nil
    }

    private static func containsControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }
}
