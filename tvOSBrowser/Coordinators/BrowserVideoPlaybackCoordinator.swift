import UIKit

@MainActor
protocol BrowserVideoPlaybackCoordinatorHost: AnyObject {
    var browserWebView: BrowserWebView? { get }
    var browserIsCursorModeEnabled: Bool { get }
    var browserFullscreenVideoPlaybackEnabled: Bool { get }
    var browserPresentedViewController: UIViewController? { get }
    var browserCurrentPageTitle: String? { get }
    func browserDOMCursorPoint() async -> CGPoint
    func browserPresentViewController(_ viewController: UIViewController)
}

@MainActor
final class BrowserVideoPlaybackCoordinator {
    private weak var host: BrowserVideoPlaybackCoordinatorHost?
    private let domInteractionService: BrowserDOMInteractionService

    init(host: BrowserVideoPlaybackCoordinatorHost, domInteractionService: BrowserDOMInteractionService) {
        self.host = host
        self.domInteractionService = domInteractionService
    }

    func playVideoUnderCursorIfAvailable() async {
        guard let host,
              host.browserFullscreenVideoPlaybackEnabled,
              let webView = host.browserWebView else {
            return
        }

        if let presented = host.browserPresentedViewController, !(presented is UIAlertController) {
            return
        }

        let point = await host.browserDOMCursorPoint()
        var videoInfo = await domInteractionService.videoInfo(atDOMPoint: point, webView: webView)
        var videoURLString = nativePlayableURLString(from: videoInfo)

        if !isNativePlayableURL(videoURLString),
           await domInteractionService.isVideoActivationTarget(atDOMPoint: point, webView: webView) {
            if let activated = await domInteractionService.activateVideoTarget(atDOMPoint: point, webView: webView, timeout: 1.5) {
                videoInfo = activated
                videoURLString = nativePlayableURLString(from: activated)
            }
        }

        guard isNativePlayableURL(videoURLString), let videoURL = URL(string: videoURLString) else {
            presentUnsupportedNativeVideoAlert(for: videoInfo)
            return
        }

        let title = (videoInfo?.title.isEmpty == false) ? videoInfo?.title : host.browserCurrentPageTitle
        presentNativeVideoPlayer(url: videoURL, title: title)
    }

    func handleSelectPressForVideoAtCursor() async -> Bool {
        guard let host,
              host.browserFullscreenVideoPlaybackEnabled,
              let webView = host.browserWebView else {
            return false
        }

        let point = await host.browserDOMCursorPoint()
        if await domInteractionService.isVideoDismissTarget(atDOMPoint: point, webView: webView) {
            return false
        }

        if let direct = await domInteractionService.directVideoInfo(atDOMPoint: point, webView: webView) {
            let directURLString = nativePlayableURLString(from: direct)
            if isNativePlayableURL(directURLString), let url = URL(string: directURLString) {
                let title = direct.title.isEmpty ? host.browserCurrentPageTitle : direct.title
                presentNativeVideoPlayer(url: url, title: title)
                return true
            }
        }

        guard await domInteractionService.isVideoActivationTarget(atDOMPoint: point, webView: webView) else {
            return false
        }

        var videoInfo = await domInteractionService.primedVideoInfo(atDOMPoint: point, webView: webView)
        if videoInfo == nil {
            videoInfo = await domInteractionService.videoInfo(atDOMPoint: point, webView: webView)
        }

        var videoURLString = nativePlayableURLString(from: videoInfo)
        if !isNativePlayableURL(videoURLString) {
            if let activated = await domInteractionService.activateVideoTarget(atDOMPoint: point, webView: webView, timeout: 1.5) {
                videoInfo = activated
                videoURLString = nativePlayableURLString(from: activated)
            }
        }

        if isNativePlayableURL(videoURLString), let url = URL(string: videoURLString) {
            let title = (videoInfo?.title.isEmpty == false) ? videoInfo?.title : host.browserCurrentPageTitle
            presentNativeVideoPlayer(url: url, title: title)
        } else {
            presentUnsupportedNativeVideoAlert(for: videoInfo)
        }
        return true
    }

    private func nativePlayableURLString(from info: BrowserVideoInfo?) -> String {
        guard let info else { return "" }
        if isNativePlayableURL(info.src) {
            return info.src
        }
        for source in info.sources where isNativePlayableURL(source) {
            return source
        }
        return info.src
    }

    private func isNativePlayableURL(_ urlString: String) -> Bool {
        guard !urlString.isEmpty else { return false }
        let lower = urlString.lowercased()
        if lower.hasPrefix("blob:") || lower.hasPrefix("data:") || lower.hasPrefix("mediastream:") {
            return false
        }
        guard let scheme = URL(string: urlString)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func presentNativeVideoPlayer(url: URL, title: String?) {
        guard let host, host.browserFullscreenVideoPlaybackEnabled else { return }
        host.browserWebView?.pauseAllMediaPlayback()
        let playerVC = BrowserNativeVideoPlayerViewController(url: url, title: title)
        host.browserPresentViewController(playerVC)
    }

    private func presentUnsupportedNativeVideoAlert(for info: BrowserVideoInfo?) {
        let summary: String
        if let sources = info?.sources, !sources.isEmpty {
            summary = sources.joined(separator: "\n")
        } else if info != nil {
            summary = "No direct media URL was exposed by the page."
        } else {
            summary = "No video element was detected under the cursor."
        }

        let alert = UIAlertController(
            title: "Native Video Unavailable",
            message: "This page is not exposing a direct video URL that AVPlayer can open.\n\nDetected sources:\n\(summary)",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        host?.browserPresentViewController(alert)
    }
}
