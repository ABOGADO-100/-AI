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

        var components = URLComponents(string: "https://api.duckduckgo.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: normalizedQuery),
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
                    title: String((decoded.Heading.isEmpty ? normalizedQuery : decoded.Heading).prefix(160)),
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
