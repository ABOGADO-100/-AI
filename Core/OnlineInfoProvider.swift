import Foundation

protocol OnlineInfoProvider {
    func fetchText(from url: URL) async throws -> String
}

struct HTTPSOnlineInfoProvider: OnlineInfoProvider {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchText(from url: URL) async throws -> String {
        guard url.scheme?.lowercased() == "https" else {
            throw URLError(.unsupportedURL)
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

        return String(decoding: data, as: UTF8.self)
    }
}
