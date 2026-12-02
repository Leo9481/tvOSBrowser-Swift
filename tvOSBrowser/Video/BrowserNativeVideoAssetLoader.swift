import AVFoundation
import Foundation
import os

final class BrowserNativeVideoAssetLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let httpProxyScheme = "browserhttp"
    private static let httpsProxyScheme = "browserhttps"
    private static let logger = Logger(subsystem: "com.tvosbrowser.swift", category: "NativeVideoAssetLoader")

    private let requestHeaders: [String: String]
    private let cookies: [HTTPCookie]
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.tvosbrowser.swift.nativevideo.assetloader")
    private var tasksByRequest = NSMapTable<AVAssetResourceLoadingRequest, URLSessionDataTask>.weakToStrongObjects()

    init(requestHeaders: [String: String] = [:], cookies: [HTTPCookie] = []) {
        self.requestHeaders = requestHeaders
        self.cookies = cookies
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        super.init()
    }

    func assetURL(forPlaybackURL playbackURL: URL) -> URL {
        guard var components = URLComponents(url: playbackURL, resolvingAgainstBaseURL: false) else {
            return playbackURL
        }
        switch components.scheme?.lowercased() {
        case "https": components.scheme = Self.httpsProxyScheme
        case "http": components.scheme = Self.httpProxyScheme
        default: break
        }
        return components.url ?? playbackURL
    }

    func attach(to asset: AVURLAsset) {
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    private func playbackURL(fromAssetURL assetURL: URL?) -> URL? {
        guard let assetURL,
              var components = URLComponents(url: assetURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        switch components.scheme?.lowercased() {
        case Self.httpsProxyScheme: components.scheme = "https"
        case Self.httpProxyScheme: components.scheme = "http"
        default: break
        }
        return components.url
    }

    private func cookieHeaderValue(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.isEmpty ? "/" : url.path
        let isHTTPS = url.scheme?.lowercased() == "https"

        let matching = cookies.filter { cookie in
            var domain = cookie.domain.lowercased()
            if domain.hasPrefix(".") { domain.removeFirst() }
            guard !domain.isEmpty, host == domain || host.hasSuffix("." + domain) else { return false }
            if cookie.isSecure && !isHTTPS { return false }
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            return path.hasPrefix(cookiePath)
        }
        guard !matching.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: matching)["Cookie"]
    }

    private func makeRequest(for playbackURL: URL, loadingRequest: AVAssetResourceLoadingRequest) -> URLRequest {
        var request = URLRequest(url: playbackURL, timeoutInterval: 30.0)
        request.httpMethod = "GET"

        let isGoogleVideo = playbackURL.host?.lowercased().contains("googlevideo.com") ?? false
        for (key, value) in requestHeaders where !value.isEmpty {
            if isGoogleVideo && key.caseInsensitiveCompare("Origin") == .orderedSame { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }

        if let cookieHeader = cookieHeaderValue(for: playbackURL), !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        if let dataRequest = loadingRequest.dataRequest {
            let start = max(0, dataRequest.currentOffset != 0 ? dataRequest.currentOffset : dataRequest.requestedOffset)
            if dataRequest.requestsAllDataToEndOfResource {
                request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
            } else if dataRequest.requestedLength > 0 {
                let end = start + Int64(dataRequest.requestedLength) - 1
                request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            }
        }
        return request
    }

    private func isPlaylistResponse(_ response: HTTPURLResponse, data: Data, requestURL: URL) -> Bool {
        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let ext = requestURL.pathExtension.lowercased()
        if contentType.contains("mpegurl") || contentType.contains("m3u") || ext == "m3u8" {
            return true
        }
        if data.count >= 7, let prefix = String(data: data.prefix(128), encoding: .utf8), prefix.contains("#EXTM3U") {
            return true
        }
        return false
    }

    private func rewritePlaylistData(_ data: Data, baseURL: URL) -> Data {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return data }
        let uriRegex = try? NSRegularExpression(pattern: "URI=\"([^\"]+)\"")

        let rewritten = text.split(separator: "\n", omittingEmptySubsequences: false).map { rawLine -> String in
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return line }
            if !trimmed.hasPrefix("#") {
                return proxyURLString(forEntry: trimmed, baseURL: baseURL)
            }
            guard let uriRegex else { return line }
            let nsLine = line as NSString
            let matches = uriRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            var mutable = line
            for match in matches.reversed() where match.numberOfRanges >= 2 {
                guard let range = Range(match.range(at: 1), in: mutable) else { continue }
                let original = String(mutable[range])
                mutable.replaceSubrange(range, with: proxyURLString(forEntry: original, baseURL: baseURL))
            }
            return mutable
        }.joined(separator: "\n")

        return rewritten.data(using: .utf8) ?? data
    }

    private func proxyURLString(forEntry entry: String, baseURL: URL) -> String {
        guard let resolved = URL(string: entry, relativeTo: baseURL)?.absoluteURL else { return entry }
        let scheme = resolved.scheme?.lowercased()
        guard scheme == "http" || scheme == "https" else { return entry }
        return assetURL(forPlaybackURL: resolved).absoluteString
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let playbackURL = playbackURL(fromAssetURL: loadingRequest.request.url) else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL))
            return false
        }

        let request = makeRequest(for: playbackURL, loadingRequest: loadingRequest)
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                self.tasksByRequest.removeObject(forKey: loadingRequest)

                if let error {
                    Self.logger.error("Resource failed: \(error.localizedDescription)")
                    loadingRequest.finishLoading(with: error)
                    return
                }
                guard let httpResponse = response as? HTTPURLResponse else {
                    loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse))
                    return
                }
                guard (200..<300).contains(httpResponse.statusCode) else {
                    let err = NSError(
                        domain: NSURLErrorDomain,
                        code: NSURLErrorBadServerResponse,
                        userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResponse.statusCode)"]
                    )
                    loadingRequest.finishLoading(with: err)
                    return
                }

                var responseData = data ?? Data()
                let isPlaylist = self.isPlaylistResponse(httpResponse, data: responseData, requestURL: playbackURL)
                if isPlaylist {
                    responseData = self.rewritePlaylistData(responseData, baseURL: playbackURL)
                }

                if let infoRequest = loadingRequest.contentInformationRequest {
                    infoRequest.contentType = isPlaylist
                        ? "application/vnd.apple.mpegurl"
                        : (httpResponse.value(forHTTPHeaderField: "Content-Type") ?? httpResponse.mimeType)
                    if httpResponse.expectedContentLength > 0 {
                        infoRequest.contentLength = httpResponse.expectedContentLength
                    } else if !responseData.isEmpty {
                        infoRequest.contentLength = Int64(responseData.count)
                    }
                    let acceptRanges = (httpResponse.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
                    infoRequest.isByteRangeAccessSupported = acceptRanges.contains("bytes") || httpResponse.statusCode == 206
                }

                if let dataRequest = loadingRequest.dataRequest, !responseData.isEmpty {
                    let startOffset = dataRequest.currentOffset != 0 ? dataRequest.currentOffset : dataRequest.requestedOffset
                    if startOffset <= 0 {
                        dataRequest.respond(with: responseData)
                    } else if startOffset < Int64(responseData.count) {
                        let startIndex = Int(startOffset)
                        var length = responseData.count - startIndex
                        if !dataRequest.requestsAllDataToEndOfResource && dataRequest.requestedLength > 0 {
                            length = min(length, dataRequest.requestedLength)
                        }
                        dataRequest.respond(with: responseData.subdata(in: startIndex..<(startIndex + length)))
                    }
                }
                loadingRequest.finishLoading()
            }
        }

        tasksByRequest.setObject(task, forKey: loadingRequest)
        task.resume()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        tasksByRequest.object(forKey: loadingRequest)?.cancel()
        tasksByRequest.removeObject(forKey: loadingRequest)
    }
}
