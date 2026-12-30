import Foundation

public enum HLSRewriteError: Error, Equatable, Sendable {
    case payloadTooLarge
    case invalidPlaylist
    case invalidRelayBaseURL
    case unsafeURI(String)
    case tokenSigningFailed
}

/// Rewrites upstream master and media M3U8 playlists into signed local relay URLs.
///
/// Rewritten references include:
/// - Variant and media segment URI lines
/// - Quoted `URI="..."` attributes in `#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-MEDIA`,
///   `#EXT-X-I-FRAME-STREAM-INF`, `#EXT-X-PART`, and `#EXT-X-PRELOAD-HINT`.
///
/// Security invariants:
/// - Enforces a strict 2 MiB maximum playlist size.
/// - Rejects non-network schemes (`file:`, `javascript:`, `data:`, credentialed URLs) everywhere,
///   including inside `#EXT-X-KEY` / `#EXT-X-MAP` attributes.
/// - Signs each rewritten upstream target URL with an ephemeral `RelayTokenSigner` token bound to
///   `(sessionID, targetURLHash, expiresAt, isPrivate)`.
public struct HLSPlaylistRewriter: Sendable {
    public static let maxPlaylistBytes = 2_000_000

    private static let uriAttributeTags: [String] = [
        "#EXT-X-KEY:",
        "#EXT-X-MAP:",
        "#EXT-X-MEDIA:",
        "#EXT-X-I-FRAME-STREAM-INF:",
        "#EXT-X-PART:",
        "#EXT-X-PRELOAD-HINT:"
    ]

    public init() {}

    public func rewrite(
        playlist: String,
        upstreamBaseURL: URL,
        relayBaseURL: URL,
        signer: RelayTokenSigner,
        sessionID: String,
        ttl: TimeInterval = 300,
        isPrivate: Bool = false,
        now: Date = Date()
    ) throws -> String {
        guard playlist.utf8.count <= Self.maxPlaylistBytes else {
            throw HLSRewriteError.payloadTooLarge
        }
        guard SafeURL.isNetworkMedia(upstreamBaseURL) else {
            throw HLSRewriteError.unsafeURI(SafeURL.display(upstreamBaseURL))
        }
        guard Self.isValidRelayBaseURL(relayBaseURL) else {
            throw HLSRewriteError.invalidRelayBaseURL
        }

        let source = playlist.hasPrefix("\u{FEFF}") ? playlist.dropFirst() : Substring(playlist)
        let lines = Self.splitLines(source)
        guard let firstNonEmpty = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              firstNonEmpty.trimmingCharacters(in: .whitespaces).hasPrefix("#EXTM3U") else {
            throw HLSRewriteError.invalidPlaylist
        }

        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                outputLines.append("")
                continue
            }

            if trimmed.hasPrefix("#") {
                if Self.hasURIAttributeTag(trimmed) {
                    let rewrittenTag = try rewriteTagURI(
                        trimmed,
                        upstreamBaseURL: upstreamBaseURL,
                        relayBaseURL: relayBaseURL,
                        signer: signer,
                        sessionID: sessionID,
                        ttl: ttl,
                        isPrivate: isPrivate,
                        now: now
                    )
                    outputLines.append(rewrittenTag)
                } else {
                    outputLines.append(String(rawLine))
                }
                continue
            }

            let signedRelayURL = try buildRelayURL(
                forRawURI: trimmed,
                upstreamBaseURL: upstreamBaseURL,
                relayBaseURL: relayBaseURL,
                signer: signer,
                sessionID: sessionID,
                ttl: ttl,
                isPrivate: isPrivate,
                now: now
            )
            outputLines.append(signedRelayURL)
        }

        return outputLines.joined(separator: "\n")
    }

    private func rewriteTagURI(
        _ line: String,
        upstreamBaseURL: URL,
        relayBaseURL: URL,
        signer: RelayTokenSigner,
        sessionID: String,
        ttl: TimeInterval,
        isPrivate: Bool,
        now: Date
    ) throws -> String {
        guard let uriRange = findURIAttributeValueRange(in: line) else {
            return line
        }
        let rawURI = String(line[uriRange])
        let signedRelayURL = try buildRelayURL(
            forRawURI: rawURI,
            upstreamBaseURL: upstreamBaseURL,
            relayBaseURL: relayBaseURL,
            signer: signer,
            sessionID: sessionID,
            ttl: ttl,
            isPrivate: isPrivate,
            now: now
        )
        var rewritten = ""
        rewritten.reserveCapacity(line.utf8.count + signedRelayURL.utf8.count)
        rewritten.append(contentsOf: line[..<uriRange.lowerBound])
        rewritten.append(signedRelayURL)
        rewritten.append(contentsOf: line[uriRange.upperBound...])
        return rewritten
    }

    private func buildRelayURL(
        forRawURI rawURI: String,
        upstreamBaseURL: URL,
        relayBaseURL: URL,
        signer: RelayTokenSigner,
        sessionID: String,
        ttl: TimeInterval,
        isPrivate: Bool,
        now: Date
    ) throws -> String {
        let cleaned = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              !cleaned.utf8.contains(where: { $0 < 0x20 || $0 == 0x7F }) else {
            throw HLSRewriteError.unsafeURI("<control-or-empty>")
        }
        guard let resolved = URL(string: cleaned, relativeTo: upstreamBaseURL)?.absoluteURL,
              SafeURL.isNetworkMedia(resolved) else {
            throw HLSRewriteError.unsafeURI(redactedSchemeLabel(cleaned))
        }

        let token: String
        do {
            token = try signer.mint(
                sessionID: sessionID,
                targetURL: resolved,
                ttl: ttl,
                isPrivate: isPrivate,
                now: now
            )
        } catch {
            throw HLSRewriteError.tokenSigningFailed
        }

        var components = URLComponents(url: relayBaseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(basePath)/relay"
        components.queryItems = [
            URLQueryItem(name: "u", value: resolved.absoluteString),
            URLQueryItem(name: "t", value: token)
        ]
        guard let finalURL = components.url?.absoluteString else {
            throw HLSRewriteError.invalidRelayBaseURL
        }
        return finalURL
    }

    private func findURIAttributeValueRange(in line: String) -> Range<String.Index>? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        var cursor = line.index(after: colon)
        let end = line.endIndex

        while cursor < end {
            while cursor < end && (line[cursor] == " " || line[cursor] == "\t" || line[cursor] == ",") {
                cursor = line.index(after: cursor)
            }
            guard cursor < end else { break }

            let keyStart = cursor
            while cursor < end && line[cursor] != "=" && line[cursor] != "," {
                cursor = line.index(after: cursor)
            }
            guard cursor < end, line[cursor] == "=" else {
                while cursor < end && line[cursor] != "," { cursor = line.index(after: cursor) }
                continue
            }
            let key = line[keyStart..<cursor].trimmingCharacters(in: .whitespaces)
            cursor = line.index(after: cursor) // skip '='

            if cursor < end && line[cursor] == "\"" {
                let valueStart = line.index(after: cursor)
                var scan = valueStart
                while scan < end && line[scan] != "\"" {
                    scan = line.index(after: scan)
                }
                guard scan < end else { return nil }
                if key == "URI" {
                    return valueStart..<scan
                }
                cursor = line.index(after: scan)
            } else {
                while cursor < end && line[cursor] != "," {
                    cursor = line.index(after: cursor)
                }
            }
        }
        return nil
    }

    private static func hasURIAttributeTag(_ line: String) -> Bool {
        for prefix in uriAttributeTags where line.hasPrefix(prefix) {
            return true
        }
        return false
    }

    private static func isValidRelayBaseURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    private static func splitLines(_ source: Substring) -> [Substring] {
        var result: [Substring] = []
        let utf8 = source.utf8
        var start = utf8.startIndex
        var cursor = start
        let end = utf8.endIndex
        while cursor < end {
            let byte = utf8[cursor]
            if byte == 0x0A || byte == 0x0D {
                result.append(source[start..<cursor])
                utf8.formIndex(after: &cursor)
                if byte == 0x0D, cursor < end, utf8[cursor] == 0x0A {
                    utf8.formIndex(after: &cursor)
                }
                start = cursor
            } else {
                utf8.formIndex(after: &cursor)
            }
        }
        result.append(source[start..<end])
        return result
    }

    private func redactedSchemeLabel(_ raw: String) -> String {
        if let colon = raw.firstIndex(of: ":") {
            return "\(raw[..<colon]):<redacted>"
        }
        return "<invalid-uri>"
    }
}
