import Foundation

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
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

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
              200..<300 ~= http.statusCode else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(DuckDuckGoResponse.self, from: data)
        var results: [OnlineSearchResult] = []

        if !decoded.AbstractText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            results.append(
                OnlineSearchResult(
                    id: "abstract",
                    title: decoded.Heading.isEmpty ? query : decoded.Heading,
                    snippet: decoded.AbstractText,
                    url: URL(string: decoded.AbstractURL)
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
                    return OnlineSearchResult(
                        id: "topic-\(index)-\(text.hashValue)",
                        title: text.split(separator: " - ", maxSplits: 1).first.map(String.init) ?? text,
                        snippet: text,
                        url: FirstURL.flatMap(URL.init(string:))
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

enum OnlineSearchFormatter {
    static func format(query: String, results: [OnlineSearchResult]) -> String {
        guard !results.isEmpty else {
            return "「\(query)」について、検索結果を取得できませんでした。別の言い方でもう一度試してみてください。"
        }

        let body = results.enumerated().map { index, result in
            let urlText = result.url?.absoluteString ?? ""
            return "\(index + 1). \(result.title)\n\(result.snippet)\(urlText.isEmpty ? "" : "\n\(urlText)")"
        }.joined(separator: "\n\n")

        return "「\(query)」の検索結果です。\n\n\(body)"
    }
}
