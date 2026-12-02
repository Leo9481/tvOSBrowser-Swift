import Foundation

@MainActor
final class BrowserNavigationService {
    private static let maximumHistoryCount = 100
    private let preferencesStore: BrowserPreferencesStore

    init(preferencesStore: BrowserPreferencesStore? = nil) {
        self.preferencesStore = preferencesStore ?? BrowserPreferencesStore()
        self.preferencesStore.ensureUserAgentConsistency()
    }

    func homePageRequest() -> URLRequest? {
        let configured = preferencesStore.homePageURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = configured.isEmpty ? "https://www.google.com" : configured
        return request(forURLString: urlString)
    }

    /// Smartly routes user input: if it looks like a URL or hostname, navigates directly
    /// (defaulting to HTTPS); otherwise performs a Google search.
    func request(forSmartInput input: String) -> URLRequest? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if looksLikeURL(trimmed) {
            return request(forEnteredAddress: trimmed)
        }
        return googleSearchRequest(forQuery: trimmed)
    }

    func request(forEnteredAddress address: String) -> URLRequest? {
        var trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            let isLocalhost = lower.hasPrefix("localhost") || lower.hasPrefix("127.") || lower.hasPrefix("192.168.") || lower.hasPrefix("10.")
            trimmed = (isLocalhost ? "http://" : "https://") + trimmed
        }
        return request(forURLString: trimmed)
    }

    func googleSearchRequest(forQuery query: String) -> URLRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components?.url else { return nil }
        return makeRequest(url: url)
    }

    func googleSearchRequest(forFailedURLString urlString: String) -> URLRequest? {
        var query = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        if query.hasSuffix("/") {
            query.removeLast()
        }
        query = query
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "www.", with: "")
        return googleSearchRequest(forQuery: query)
    }

    func updateTab(_ tab: BrowserTabViewModel, pageTitle: String?, currentURLString: String?) {
        let safeTitle = (pageTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeURL = currentURLString ?? ""
        tab.title = safeTitle.isEmpty ? (URL(string: safeURL)?.host ?? "New Tab") : safeTitle
        tab.urlString = safeURL
        persistHistoryItem(urlString: safeURL, title: safeTitle)
    }

    func shouldIgnoreLoadError(_ error: Error) -> Bool {
        let nsError = error as NSError
        // NSURLErrorCancelled (-999), WebKit frame load interrupted (102), plugin handled load (204)
        return nsError.code == NSURLErrorCancelled || nsError.code == 999 || nsError.code == 204 || nsError.code == 102
    }

    func request(forURLString urlString: String) -> URLRequest? {
        guard let url = URL(string: urlString) else { return nil }
        return makeRequest(url: url)
    }

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        let ua = preferencesStore.userAgent
        if !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        return request
    }

    private func looksLikeURL(_ input: String) -> Bool {
        if input.contains(" ") { return false }
        let lower = input.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return true }
        if lower.hasPrefix("localhost") { return true }
        return input.contains(".") && !input.hasPrefix(".") && !input.hasSuffix(".")
    }

    private func persistHistoryItem(urlString: String, title: String) {
        guard !urlString.isEmpty else { return }

        var history = preferencesStore.history
        if let latest = history.first, latest.first == urlString {
            history[0] = [urlString, title]
        } else {
            history.insert([urlString, title], at: 0)
        }
        if history.count > Self.maximumHistoryCount {
            history = Array(history.prefix(Self.maximumHistoryCount))
        }
        preferencesStore.history = history
    }
}
