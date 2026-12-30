import Foundation

@MainActor
enum BrowserElementHiding {
    private enum Segment {
        case literal(String)
        case domains
        case preferences
    }

    private static let domainsToken = "$USER_UNPROTECTED_DOMAINS$"
    private static let preferencesToken = "$USER_PREFERENCES$"

    private static let domainsEncoder = JSONEncoder()

    /// Pre-bakes `$CONTENT_SCOPE$` and tokenizes placeholders once at startup so every navigation
    /// assembles the injection script in one pre-sized pass instead of scanning hundreds of KB 3×.
    private static let compiledTemplate: (segments: [Segment], literalLength: Int)? = {
        guard let templateURL = Bundle.main.url(forResource: "ElementHiding", withExtension: "js"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8),
              let configURL = Bundle.main.url(forResource: "element-hiding-config", withExtension: "json"),
              let configuration = try? String(contentsOf: configURL, encoding: .utf8) else {
            return nil
        }
        let scoped = template.replacingOccurrences(of: "$CONTENT_SCOPE$", with: configuration)
        return tokenize(scoped)
    }()

    static func script(unprotectedDomains: Set<String>) -> String? {
        guard let compiled = compiledTemplate else { return nil }
        let domainsJSON: String
        if unprotectedDomains.isEmpty {
            domainsJSON = "[]"
        } else {
            guard let data = try? domainsEncoder.encode(unprotectedDomains.sorted()) else { return nil }
            domainsJSON = String(decoding: data, as: UTF8.self)
        }
        let preferencesJSON = #"{"debug":false,"platform":{"name":"ios","version":"1.0.0"},"sessionKey":"\#(UUID().uuidString)"}"#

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

    private static func tokenize(_ source: String) -> (segments: [Segment], literalLength: Int) {
        var segments: [Segment] = []
        var literalLength = 0
        var cursor = source.startIndex

        while cursor < source.endIndex {
            let domainRange = source.range(of: domainsToken, range: cursor..<source.endIndex)
            let prefsRange = source.range(of: preferencesToken, range: cursor..<source.endIndex)

            let nextMatch: (range: Range<String.Index>, token: Segment)?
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

        return (segments, literalLength)
    }
}
