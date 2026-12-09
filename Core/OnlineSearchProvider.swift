import Foundation
#if canImport(UIKit)
import UIKit
#endif

struct OnlineSearchResult: Identifiable, Codable {
    let id: String
    let title: String
    let snippet: String
    let url: URL?
}

protocol OnlineSearchProvider {
    func search(query: String) async throws -> [OnlineSearchResult]
}

struct DuckDuckGoSearchProvider: OnlineSearchProvider {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(query: String) async throws -> [OnlineSearchResult] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else { return [] }
        guard normalizedQuery.count <= 300 else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        // The Instant Answer API is useful for concise summaries, but it often
        // returns no web results for ordinary or recent queries. Fall back to
        // DuckDuckGo's public HTML results instead of treating that as no search.
        do {
            let instantResults = try await searchInstantAnswers(query: normalizedQuery)
            if !instantResults.isEmpty {
                return instantResults
            }
        } catch {
            // Try the public web-results endpoint below.
        }

        return try await searchWebResults(query: normalizedQuery)
    }

    private func searchInstantAnswers(query: String) async throws -> [OnlineSearchResult] {
        var components = URLComponents(string: "https://api.duckduckgo.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "no_html", value: "1"),
            URLQueryItem(name: "skip_disambig", value: "1")
        ]

        guard let url = components?.url else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              200..<300 ~= http.statusCode,
              data.count <= 1_000_000 else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(DuckDuckGoResponse.self, from: data)
        var results: [OnlineSearchResult] = []

        if !decoded.AbstractText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            results.append(
                OnlineSearchResult(
                    id: "abstract",
                    title: String((decoded.Heading.isEmpty ? query : decoded.Heading).prefix(160)),
                    snippet: String(decoded.AbstractText.prefix(1_000)),
                    url: PromptInjectionPolicy.safeHTTPSURL(URL(string: decoded.AbstractURL))
                )
            )
        }

        for (index, topic) in decoded.RelatedTopics.prefix(5).enumerated() {
            if let result = topic.asResult(index: index) {
                results.append(result)
            }
        }

        return results
    }

    private func searchWebResults(query: String) async throws -> [OnlineSearchResult] {
        var components = URLComponents(string: "https://html.duckduckgo.com/html/")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components?.url else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("STLA iOS assistant", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              200..<300 ~= http.statusCode,
              data.count <= 2_000_000 else {
            throw URLError(.badServerResponse)
        }

        return DuckDuckGoHTMLSearchParser.parse(String(decoding: data, as: UTF8.self))
    }

    private struct DuckDuckGoResponse: Decodable {
        let Heading: String
        let AbstractText: String
        let AbstractURL: String
        let RelatedTopics: [RelatedTopic]

        struct RelatedTopic: Decodable {
            let Text: String?
            let FirstURL: String?
            let Topics: [RelatedTopic]?

            func asResult(index: Int) -> OnlineSearchResult? {
                if let text = Text, !text.isEmpty {
                    let title = String((text.components(separatedBy: " - ").first ?? text).prefix(160))
                    let safeURL = FirstURL.flatMap { rawURL -> URL? in
                        PromptInjectionPolicy.safeHTTPSURL(URL(string: rawURL))
                    }
                    return OnlineSearchResult(
                        id: "topic-\(index)",
                        title: title,
                        snippet: String(text.prefix(1_000)),
                        url: safeURL
                    )
                }

                if let nested = Topics?.first {
                    return nested.asResult(index: index)
                }

                return nil
            }
        }
    }
}



/// Small, dependency-free parser for DuckDuckGo's public HTML result page.
/// Only HTTPS links are returned; tracker links are unwrapped before validation.
enum DuckDuckGoHTMLSearchParser {
    static func parse(_ html: String, limit: Int = 5) -> [OnlineSearchResult] {
        guard limit > 0 else { return [] }
        let anchors = matchingElements(
            pattern: #"(?is)<a\\b([^>]*)>(.*?)</a>"#,
            in: html
        )
        let snippets = matchingElements(
            pattern: #"(?is)<(?:a|div)\\b([^>]*)>(.*?)</(?:a|div)>"#,
            in: html
        ).compactMap { attributes, body -> String? in
            guard attributes["class"]?.contains("result__snippet") == true else { return nil }
            let value = cleanText(body)
            return value.isEmpty ? nil : String(value.prefix(1_000))
        }

        var results: [OnlineSearchResult] = []
        var seenURLs = Set<String>()

        for (attributes, body) in anchors {
            guard attributes["class"]?.contains("result__a") == true,
                  let rawHref = attributes["href"],
                  let url = resolvedHTTPSURL(from: rawHref),
                  !seenURLs.contains(url.absoluteString) else {
                continue
            }

            let title = cleanText(body)
            guard !title.isEmpty else { continue }
            seenURLs.insert(url.absoluteString)

            let snippet = snippets.indices.contains(results.count) ? snippets[results.count] : ""
            results.append(
                OnlineSearchResult(
                    id: "web-\\(results.count)",
                    title: String(title.prefix(160)),
                    snippet: snippet,
                    url: url
                )
            )
            if results.count >= min(limit, 10) {
                break
            }
        }
        return results
    }

    private static func matchingElements(
        pattern: String,
        in html: String
    ) -> [([String: String], String)] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let source = html as NSString
        let fullRange = NSRange(location: 0, length: source.length)
        return regex.matches(in: html, range: fullRange).compactMap { match in
            guard match.numberOfRanges >= 3 else { return nil }
            let attributeText = source.substring(with: match.range(at: 1))
            let body = source.substring(with: match.range(at: 2))
            return (parseAttributes(attributeText), body)
        }
    }

    private static func parseAttributes(_ source: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?is)([a-z_:][a-z0-9_:.:-]*)\\s*=\\s*(?:"([^"]*)"|'([^']*)')"#
        ) else { return [:] }
        let text = source as NSString
        let range = NSRange(location: 0, length: text.length)
        var values: [String: String] = [:]
        for match in regex.matches(in: source, range: range) {
            guard match.numberOfRanges >= 4 else { continue }
            let key = text.substring(with: match.range(at: 1)).lowercased()
            let valueRange = match.range(at: 2).location == NSNotFound
                ? match.range(at: 3)
                : match.range(at: 2)
            values[key] = decodeEntities(text.substring(with: valueRange))
        }
        return values
    }

    private static func cleanText(_ html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<[^>]+>"#) else {
            return decodeEntities(html).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let range = NSRange(location: 0, length: (html as NSString).length)
        let plain = regex.stringByReplacingMatches(in: html, range: range, withTemplate: " ")
        return decodeEntities(plain)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func resolvedHTTPSURL(from rawValue: String) -> URL? {
        let decoded = decodeEntities(rawValue)
        guard let candidate = URL(string: decoded, relativeTo: URL(string: "https://duckduckgo.com/"))?.absoluteURL else {
            return nil
        }

        var destination = candidate
        let host = candidate.host?.lowercased() ?? ""
        if (host == "duckduckgo.com" || host.hasSuffix(".duckduckgo.com")),
           let components = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
           let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
           let unwrapped = URL(string: target) {
            destination = unwrapped
        }

        return PromptInjectionPolicy.safeHTTPSURL(destination)
    }
}

enum SocialPlatform: String, CaseIterable {
    case instagram
    case tiktok

    var displayName: String {
        switch self {
        case .instagram: return "Instagram"
        case .tiktok: return "TikTok"
        }
    }

    var webURL: URL {
        switch self {
        case .instagram:
            return URL(string: "https://www.instagram.com/")!
        case .tiktok:
            return URL(string: "https://www.tiktok.com/")!
        }
    }

    func searchQuery(for query: String) -> String {
        switch self {
        case .instagram:
            return "site:instagram.com \(query)"
        case .tiktok:
            return "site:tiktok.com \(query)"
        }
    }
}

#if canImport(UIKit)
enum SocialMediaAccess {
    static func open(_ platform: SocialPlatform) -> Bool {
        guard UIApplication.shared.canOpenURL(platform.webURL) else {
            return false
        }

        UIApplication.shared.open(platform.webURL)
        return true
    }
}
#endif

enum OnlineSearchFormatter {
    static func format(
        query: String,
        results: [OnlineSearchResult],
        summary: String? = nil
    ) -> String {
        guard !results.isEmpty else {
            return "「\(query)」について、検索結果を取得できませんでした。別の言い方でもう一度試してみてください。"
        }

        let limitedResults = Array(results.prefix(5))
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            let sources = limitedResults.enumerated().map { index, result in
                let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let urlLine = validatedSourceURL(result.url).map { "\n\($0)" } ?? ""
                return "[\(index + 1)] \(title.isEmpty ? "タイトルなし" : title)\(urlLine)"
            }.joined(separator: "\n")

            return """
            「\(query)」について調べました。

            \(summary)

            参照元:
            \(sources)

            ※これは取得できた検索結果の要約です。重要な判断に使う場合は、参照元の本文や公的な一次情報も確認してください。
            """
        }

        let body = limitedResults.enumerated().map { index, result in
            let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = String(result.snippet.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
            let urlLine = validatedSourceURL(result.url).map { "\n\($0)" } ?? ""
            return "\(index + 1). \(title.isEmpty ? "タイトルなし" : title)\n\(snippet)\(urlLine)"
        }.joined(separator: "\n\n")

        return "「\(query)」の検索結果です。\n\n\(body)"
    }

    private static func validatedSourceURL(_ url: URL?) -> String? {
        PromptInjectionPolicy.safeHTTPSURLString(url)
    }
}
