import Foundation

private enum ElementHidingSegment: Sendable {
    case literal(String)
    case domains
    case preferences
}

private struct CompiledElementHidingTemplate: Sendable {
    let segments: [ElementHidingSegment]
    let literalLength: Int
    let emptyDomainsSegments: [ElementHidingSegment]
    let emptyDomainsLiteralLength: Int
}

/// Thread-safe lazy cache so element-hiding bundle assets can be read and tokenized off-main
/// during browser startup while still falling back transparently if requested synchronously.
private final class ElementHidingTemplateCache: @unchecked Sendable {
    private static let domainsToken = "$USER_UNPROTECTED_DOMAINS$"
    private static let preferencesToken = "$USER_PREFERENCES$"

    private let lock = NSLock()
    private var loaded = false
    private var cached: CompiledElementHidingTemplate?

    var isLoaded: Bool {
        lock.withLock { loaded }
    }

    func getOrCompile() -> CompiledElementHidingTemplate? {
        let (alreadyLoaded, existing) = lock.withLock { (loaded, cached) }
        if alreadyLoaded { return existing }
        let compiled = Self.compileBundledTemplate()
        return lock.withLock {
            if !loaded {
                cached = compiled
                loaded = true
            }
            return cached
        }
    }

    private static func compileBundledTemplate() -> CompiledElementHidingTemplate? {
        guard let templateURL = Bundle.main.url(forResource: "ElementHiding", withExtension: "js"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8),
              let configURL = Bundle.main.url(forResource: "element-hiding-config", withExtension: "json"),
              let configuration = try? String(contentsOf: configURL, encoding: .utf8) else {
            return nil
        }
        let scoped = template.replacingOccurrences(of: "$CONTENT_SCOPE$", with: configuration)
        return tokenize(scoped)
    }

    private static func tokenize(_ source: String) -> CompiledElementHidingTemplate {
        var segments: [ElementHidingSegment] = []
        var literalLength = 0
        var cursor = source.startIndex

        while cursor < source.endIndex {
            let domainRange = source.range(of: domainsToken, range: cursor..<source.endIndex)
            let prefsRange = source.range(of: preferencesToken, range: cursor..<source.endIndex)

            let nextMatch: (range: Range<String.Index>, token: ElementHidingSegment)?
            switch (domainRange, prefsRange) {
            case let (d?, p?):
                nextMatch = d.lowerBound <= p.lowerBound ? (d, .domains) : (p, .preferences)
            case let (d?, nil):
                nextMatch = (d, .domains)
            case let (nil, p?):
                nextMatch = (p, .preferences)
            case (nil, nil):
                nextMatch = nil
            }

            guard let match = nextMatch else {
                let tail = String(source[cursor..<source.endIndex])
                literalLength += tail.count
                segments.append(.literal(tail))
                break
            }

            if cursor < match.range.lowerBound {
                let chunk = String(source[cursor..<match.range.lowerBound])
                literalLength += chunk.count
                segments.append(.literal(chunk))
            }
            segments.append(match.token)
            cursor = match.range.upperBound
        }

        // Pre-fold `"[]"` into adjacent literal chunks for the common empty-unprotected-domains case.
        var emptySegments: [ElementHidingSegment] = []
        var emptyLiteralLength = 0
        var pendingLiteral = ""
        for segment in segments {
            switch segment {
            case .literal(let chunk):
                pendingLiteral.append(chunk)
            case .domains:
                pendingLiteral.append("[]")
            case .preferences:
                if !pendingLiteral.isEmpty {
                    emptyLiteralLength += pendingLiteral.count
                    emptySegments.append(.literal(pendingLiteral))
                    pendingLiteral = ""
                }
                emptySegments.append(.preferences)
            }
        }
        if !pendingLiteral.isEmpty {
            emptyLiteralLength += pendingLiteral.count
            emptySegments.append(.literal(pendingLiteral))
        }

        return CompiledElementHidingTemplate(
            segments: segments,
            literalLength: literalLength,
            emptyDomainsSegments: emptySegments,
            emptyDomainsLiteralLength: emptyLiteralLength
        )
    }
}

private let elementHidingTemplateCache = ElementHidingTemplateCache()

@MainActor
enum BrowserElementHiding {
    private static let domainsEncoder = JSONEncoder()

    /// Starts reading and tokenizing bundled element-hiding assets off the main thread.
    static func prewarm() {
        guard !elementHidingTemplateCache.isLoaded else { return }
        Task.detached(priority: .userInitiated) {
            _ = elementHidingTemplateCache.getOrCompile()
        }
    }

    static func script(unprotectedDomains: Set<String>) -> String? {
        guard let compiled = elementHidingTemplateCache.getOrCompile() else { return nil }
        let preferencesJSON = #"{"debug":false,"platform":{"name":"ios","version":"1.0.0"},"sessionKey":"\#(UUID().uuidString)"}"#

        if unprotectedDomains.isEmpty {
            var output = String()
            output.reserveCapacity(compiled.emptyDomainsLiteralLength + preferencesJSON.count)
            for segment in compiled.emptyDomainsSegments {
                switch segment {
                case .literal(let chunk):
                    output.append(chunk)
                case .preferences:
                    output.append(preferencesJSON)
                case .domains:
                    output.append("[]")
                }
            }
            return output
        }

        guard let data = try? domainsEncoder.encode(unprotectedDomains.sorted()) else { return nil }
        let domainsJSON = String(decoding: data, as: UTF8.self)

        var output = String()
        output.reserveCapacity(compiled.literalLength + domainsJSON.count + preferencesJSON.count)
        for segment in compiled.segments {
            switch segment {
            case .literal(let chunk):
                output.append(chunk)
            case .domains:
                output.append(domainsJSON)
            case .preferences:
                output.append(preferencesJSON)
            }
        }
        return output
    }
}
