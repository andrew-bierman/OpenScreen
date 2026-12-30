import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum DLNAProtocolError: Error, Equatable, Sendable {
    case invalidControlURL
    case nonLocalControlURL
    case unsupportedMediaURL
    case privateMediaDisallowed
    case invalidSeekPosition
    case malformedSOAPResponse
}

public enum DLNATransportState: String, Equatable, Sendable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case stopped = "STOPPED"
    case transitioning = "TRANSITIONING"
    case noMediaPresent = "NO_MEDIA_PRESENT"
    case unknown = "UNKNOWN"

    public init(rawTransportState: String) {
        self = DLNATransportState(rawValue: rawTransportState.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) ?? .unknown
    }
}

public struct DLNAPositionInfo: Equatable, Sendable {
    public let trackDurationSeconds: TimeInterval?
    public let relativeTimeSeconds: TimeInterval?
    public let trackURI: String?

    public init(
        trackDurationSeconds: TimeInterval?,
        relativeTimeSeconds: TimeInterval?,
        trackURI: String?
    ) {
        self.trackDurationSeconds = trackDurationSeconds
        self.relativeTimeSeconds = relativeTimeSeconds
        self.trackURI = trackURI
    }
}

public struct DLNATransportInfo: Equatable, Sendable {
    public let state: DLNATransportState
    public let status: String
    public let speed: String

    public init(state: DLNATransportState, status: String, speed: String) {
        self.state = state
        self.status = status
        self.speed = speed
    }
}

/// Constructed UPnP AVTransport:1 SOAP HTTP POST request with privacy-redacted descriptions.
public struct DLNASOAPRequest: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: URL
    public let soapAction: String
    public let headers: [String: String]
    public let body: String

    public var safeTargetDescription: String { SafeURL.display(url) }
    public var description: String { "DLNASOAPRequest(\(soapAction) -> \(safeTargetDescription))" }
    public var debugDescription: String { description }

    public init(url: URL, soapAction: String, headers: [String: String], body: String) {
        self.url = url
        self.soapAction = soapAction
        self.headers = headers
        self.body = body
    }
}

/// Pure Swift 6 UPnP AVTransport:1 SOAP builder, XML/DIDL-Lite escaper, response parser,
/// and strict local-network control-URL SSRF guard.
public enum DLNAProtocol: Sendable {
    public static let avTransportServiceType = "urn:schemas-upnp-org:service:AVTransport:1"
    public static let maxSOAPResponseBytes = 512 * 1024
    public static let maxSeekSeconds: TimeInterval = 99 * 3600 + 59 * 60 + 59

    // MARK: - Strict Local-Network Control URL Guard

    /// Returns `true` only for `http`/`https` LAN control endpoints (RFC 1918 IPv4, IPv4 link-local
    /// excluding cloud metadata `169.254.169.254`, IPv6 link-local `fe80::/10` / ULA `fc00::/7`,
    /// or `.local` mDNS hostnames) without embedded credentials.
    public static func isAllowedControlURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.user == nil,
              url.password == nil,
              var host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty, host.unicodeScalars.allSatisfy(\.isASCII) else {
            return false
        }

        if host.contains(":") {
            let bare = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
            var addr6 = in6_addr()
            guard inet_pton(AF_INET6, bare, &addr6) == 1 else { return false }
            return withUnsafeBytes(of: &addr6) { isLocalLANIPv6($0) }
        }

        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            let value = UInt32(bigEndian: addr4.s_addr)
            let a = UInt8(value >> 24)
            let b = UInt8((value >> 16) & 0xFF)
            let c = UInt8((value >> 8) & 0xFF)
            let d = UInt8(value & 0xFF)
            return isLocalLANIPv4(a, b, c, d)
        }

        // Reject legacy non-dotted numeric IP literals (e.g. 2130706433, 127.1).
        if inet_aton(host, &addr4) != 0 {
            return false
        }

        // Allow strictly valid `.local` mDNS hostnames (excluding bare `.local` or `localhost.local`).
        guard host.hasSuffix(".local"), host.count > 6 else { return false }
        let stem = host.dropLast(6)
        guard !stem.isEmpty, stem != "localhost", !stem.hasPrefix("."), !stem.hasSuffix(".") else {
            return false
        }
        return stem.utf8.allSatisfy { byte in
            (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 45 || byte == 46
        }
    }

    private static func isLocalLANIPv4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        switch (a, b) {
        case (10, _):
            return true
        case (172, 16...31):
            return true
        case (192, 168):
            return true
        case (169, 254):
            // Block cloud instance metadata service (IMDS) even inside link-local range.
            return !(c == 169 && d == 254)
        default:
            return false
        }
    }

    private static func isLocalLANIPv6(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard bytes.count == 16 else { return false }
        // Exclude :: and ::1 explicitly.
        var allZeroPrefix = true
        for idx in 0..<15 where bytes[idx] != 0 {
            allZeroPrefix = false
            break
        }
        if allZeroPrefix { return false }
        // IPv4-mapped ::ffff:a.b.c.d -> delegate to IPv4 LAN rules.
        var mappedPrefixZero = true
        for idx in 0..<10 where bytes[idx] != 0 {
            mappedPrefixZero = false
            break
        }
        if mappedPrefixZero && bytes[10] == 0xFF && bytes[11] == 0xFF {
            return isLocalLANIPv4(bytes[12], bytes[13], bytes[14], bytes[15])
        }
        // fe80::/10 link-local or fc00::/7 Unique Local Address (ULA).
        let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
        let isULA = (bytes[0] & 0xFE) == 0xFC
        return isLinkLocal || isULA
    }

    // MARK: - XML & DIDL-Lite Escaping

    /// Escapes XML metacharacters (`&`, `<`, `>`, `"`, `'`) and strips XML 1.0 illegal control scalars.
    public static func escapeXML(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isIllegalControl = (value < 0x20 && value != 0x09 && value != 0x0A && value != 0x0D)
                || value == 0x7F
                || value == 0xFFFE
                || value == 0xFFFF
            if isIllegalControl { continue }
            switch scalar {
            case "&": output.append("&amp;")
            case "<": output.append("&lt;")
            case ">": output.append("&gt;")
            case "\"": output.append("&quot;")
            case "'": output.append("&apos;")
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    /// Builds a strictly escaped DIDL-Lite metadata XML fragment for `SetAVTransportURI`.
    public static func didlLiteMetadata(
        title: String,
        mediaURL: URL,
        kind: MediaKind
    ) -> String {
        let safeTitle = escapeXML(title.isEmpty ? "OpenScreen Video" : title)
        let safeURL = escapeXML(mediaURL.absoluteString)
        let mimeType = mimeType(for: kind, url: mediaURL)
        let protocolInfo = "http-get:*:\(mimeType):*"
        return """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"><item id="0" parentID="-1" restricted="1"><dc:title>\(safeTitle)</dc:title><upnp:class>object.item.videoItem</upnp:class><res protocolInfo="\(protocolInfo)">\(safeURL)</res></item></DIDL-Lite>
        """
    }

    private static func mimeType(for kind: MediaKind, url: URL) -> String {
        switch kind {
        case .hls:
            return "application/vnd.apple.mpegurl"
        case .dash:
            return "application/dash+xml"
        case .progressive:
            switch url.pathExtension.lowercased() {
            case "mov": return "video/quicktime"
            case "m4v": return "video/x-m4v"
            case "webm": return "video/webm"
            default: return "video/mp4"
            }
        case .unknown:
            return "video/mp4"
        }
    }

    // MARK: - SOAP Action Builders

    public static func setAVTransportURI(
        controlURL: URL,
        candidate: MediaCandidate,
        instanceID: Int = 0,
        allowPrivateMedia: Bool = false
    ) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        guard SafeURL.isNetworkMedia(candidate.url) else {
            throw DLNAProtocolError.unsupportedMediaURL
        }
        if candidate.isPrivate && !allowPrivateMedia {
            throw DLNAProtocolError.privateMediaDisallowed
        }

        let safeURI = escapeXML(candidate.url.absoluteString)
        let didl = didlLiteMetadata(title: candidate.title, mediaURL: candidate.url, kind: candidate.kind)
        let escapedMetadata = escapeXML(didl)
        let body = soapEnvelope(
            action: "SetAVTransportURI",
            arguments: """
            <InstanceID>\(max(0, instanceID))</InstanceID><CurrentURI>\(safeURI)</CurrentURI><CurrentURIMetaData>\(escapedMetadata)</CurrentURIMetaData>
            """
        )
        return makeRequest(controlURL: controlURL, action: "SetAVTransportURI", body: body)
    }

    public static func play(
        controlURL: URL,
        speed: String = "1",
        instanceID: Int = 0
    ) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        let safeSpeed = escapeXML(speed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "1" : speed)
        let body = soapEnvelope(
            action: "Play",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID><Speed>\(safeSpeed)</Speed>"
        )
        return makeRequest(controlURL: controlURL, action: "Play", body: body)
    }

    public static func pause(controlURL: URL, instanceID: Int = 0) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        let body = soapEnvelope(
            action: "Pause",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID>"
        )
        return makeRequest(controlURL: controlURL, action: "Pause", body: body)
    }

    public static func stop(controlURL: URL, instanceID: Int = 0) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        let body = soapEnvelope(
            action: "Stop",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID>"
        )
        return makeRequest(controlURL: controlURL, action: "Stop", body: body)
    }

    public static func seek(
        controlURL: URL,
        seconds: TimeInterval,
        instanceID: Int = 0
    ) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        guard let target = formatUPnPTime(seconds) else {
            throw DLNAProtocolError.invalidSeekPosition
        }
        let body = soapEnvelope(
            action: "Seek",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID><Unit>REL_TIME</Unit><Target>\(target)</Target>"
        )
        return makeRequest(controlURL: controlURL, action: "Seek", body: body)
    }

    public static func getPositionInfo(controlURL: URL, instanceID: Int = 0) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        let body = soapEnvelope(
            action: "GetPositionInfo",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID>"
        )
        return makeRequest(controlURL: controlURL, action: "GetPositionInfo", body: body)
    }

    public static func getTransportInfo(controlURL: URL, instanceID: Int = 0) throws -> DLNASOAPRequest {
        try validateControlURL(controlURL)
        let body = soapEnvelope(
            action: "GetTransportInfo",
            arguments: "<InstanceID>\(max(0, instanceID))</InstanceID>"
        )
        return makeRequest(controlURL: controlURL, action: "GetTransportInfo", body: body)
    }

    private static func validateControlURL(_ url: URL) throws {
        guard url.scheme != nil, url.host != nil else {
            throw DLNAProtocolError.invalidControlURL
        }
        guard isAllowedControlURL(url) else {
            throw DLNAProtocolError.nonLocalControlURL
        }
    }

    private static func soapEnvelope(action: String, arguments: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:\(action) xmlns:u="\(avTransportServiceType)">\(arguments)</u:\(action)></s:Body></s:Envelope>
        """
    }

    private static func makeRequest(controlURL: URL, action: String, body: String) -> DLNASOAPRequest {
        let soapAction = "\"\(avTransportServiceType)#\(action)\""
        return DLNASOAPRequest(
            url: controlURL,
            soapAction: soapAction,
            headers: [
                "Content-Type": "text/xml; charset=\"utf-8\"",
                "SOAPACTION": soapAction
            ],
            body: body
        )
    }

    // MARK: - SOAP Response Parsers

    public static func parseGetPositionInfoResponse(_ xml: String) throws -> DLNAPositionInfo {
        guard !xml.isEmpty, xml.utf8.count <= maxSOAPResponseBytes,
              !xml.localizedCaseInsensitiveContains("<!DOCTYPE"),
              xml.contains("GetPositionInfoResponse") else {
            throw DLNAProtocolError.malformedSOAPResponse
        }
        let durationRaw = extractTagText(named: "TrackDuration", in: xml)
        let relTimeRaw = extractTagText(named: "RelTime", in: xml)
        let trackURI = extractTagText(named: "TrackURI", in: xml).map(unescapeXMLEntities)
        return DLNAPositionInfo(
            trackDurationSeconds: durationRaw.flatMap(parseUPnPTime),
            relativeTimeSeconds: relTimeRaw.flatMap(parseUPnPTime),
            trackURI: trackURI.flatMap { $0.isEmpty || $0 == "NOT_IMPLEMENTED" ? nil : $0 }
        )
    }

    public static func parseGetTransportInfoResponse(_ xml: String) throws -> DLNATransportInfo {
        guard !xml.isEmpty, xml.utf8.count <= maxSOAPResponseBytes,
              !xml.localizedCaseInsensitiveContains("<!DOCTYPE"),
              xml.contains("GetTransportInfoResponse"),
              let rawState = extractTagText(named: "CurrentTransportState", in: xml) else {
            throw DLNAProtocolError.malformedSOAPResponse
        }
        let status = extractTagText(named: "CurrentTransportStatus", in: xml).map(unescapeXMLEntities) ?? "OK"
        let speed = extractTagText(named: "CurrentSpeed", in: xml).map(unescapeXMLEntities) ?? "1"
        return DLNATransportInfo(
            state: DLNATransportState(rawTransportState: rawState),
            status: status,
            speed: speed
        )
    }

    /// Formats non-negative seconds as UPnP `HH:MM:SS` (`00:00:00` through `99:59:59`).
    public static func formatUPnPTime(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= 0, seconds <= maxSeekSeconds else { return nil }
        let whole = Int(seconds.rounded(.down))
        let h = whole / 3600
        let m = (whole % 3600) / 60
        let s = whole % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    /// Parses UPnP duration / `RelTime` strings (`H:MM:SS`, `HH:MM:SS`, `HH:MM:SS.fff`).
    public static func parseUPnPTime(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "NOT_IMPLEMENTED" else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let hours = Int(parts[0]), hours >= 0,
              let minutes = Int(parts[1]), (0..<60).contains(minutes) else {
            return nil
        }
        let secSlice = parts[2]
        let seconds: Double
        if let dotIdx = secSlice.firstIndex(of: ".") {
            guard let wholeSec = Int(secSlice[..<dotIdx]), (0..<60).contains(wholeSec),
                  let frac = Double("0" + secSlice[dotIdx...]), frac.isFinite, frac >= 0 else {
                return nil
            }
            seconds = Double(wholeSec) + frac
        } else {
            guard let wholeSec = Int(secSlice), (0..<60).contains(wholeSec) else { return nil }
            seconds = Double(wholeSec)
        }
        return Double(hours * 3600 + minutes * 60) + seconds
    }

    private static func extractTagText(named tag: String, in xml: String) -> String? {
        let openToken = "<\(tag)"
        let closeToken = "</\(tag)>"
        guard let openRange = xml.range(of: openToken) else { return nil }
        guard let openEnd = xml[openRange.upperBound...].firstIndex(of: ">") else { return nil }
        let contentStart = xml.index(after: openEnd)
        guard let closeRange = xml.range(of: closeToken, range: contentStart..<xml.endIndex) else {
            return nil
        }
        return String(xml[contentStart..<closeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescapeXMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var output = ""
        output.reserveCapacity(text.utf8.count)
        let utf8 = text.utf8
        var chunkStart = utf8.startIndex
        var cursor = chunkStart
        let end = utf8.endIndex

        func match(_ literal: StaticString, at pos: String.Index) -> String.Index? {
            let count = literal.utf8CodeUnitCount
            guard let targetEnd = utf8.index(pos, offsetBy: count, limitedBy: end) else { return nil }
            let ok = literal.withUTF8Buffer { expected -> Bool in
                var p = pos
                for i in 0..<count {
                    if utf8[p] != expected[i] { return false }
                    utf8.formIndex(after: &p)
                }
                return true
            }
            return ok ? targetEnd : nil
        }

        while cursor < end {
            if utf8[cursor] == 0x26 {
                if let next = match("&lt;", at: cursor) {
                    output.append(contentsOf: text[chunkStart..<cursor]); output.append("<")
                    cursor = next; chunkStart = next; continue
                }
                if let next = match("&gt;", at: cursor) {
                    output.append(contentsOf: text[chunkStart..<cursor]); output.append(">")
                    cursor = next; chunkStart = next; continue
                }
                if let next = match("&quot;", at: cursor) {
                    output.append(contentsOf: text[chunkStart..<cursor]); output.append("\"")
                    cursor = next; chunkStart = next; continue
                }
                if let next = match("&apos;", at: cursor) {
                    output.append(contentsOf: text[chunkStart..<cursor]); output.append("'")
                    cursor = next; chunkStart = next; continue
                }
                if let next = match("&amp;", at: cursor) {
                    output.append(contentsOf: text[chunkStart..<cursor]); output.append("&")
                    cursor = next; chunkStart = next; continue
                }
            }
            utf8.formIndex(after: &cursor)
        }
        if chunkStart < end {
            output.append(contentsOf: text[chunkStart..<end])
        }
        return output
    }
}
