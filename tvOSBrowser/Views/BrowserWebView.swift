import UIKit

@MainActor
protocol BrowserWebViewDelegate: AnyObject {
    func webView(_ webView: BrowserWebView, shouldStartLoadWith request: URLRequest?, navigationType: Int) -> Bool
    func webView(_ webView: BrowserWebView, shouldCreateNewTabWith request: URLRequest?, navigationType: Int) -> Bool
    func webViewDidStartLoad(_ webView: BrowserWebView)
    func webViewDidFinishLoad(_ webView: BrowserWebView)
    func webView(_ webView: BrowserWebView, didFailLoadWithError error: Error)
    func webView(_ webView: BrowserWebView, didUpdateProgress progress: Double)
    func webView(_ webView: BrowserWebView, didBlockPopupOrRedirect message: String)
}

extension BrowserWebViewDelegate {
    func webView(_ webView: BrowserWebView, shouldStartLoadWith request: URLRequest?, navigationType: Int) -> Bool { true }
    func webView(_ webView: BrowserWebView, shouldCreateNewTabWith request: URLRequest?, navigationType: Int) -> Bool { false }
    func webViewDidStartLoad(_ webView: BrowserWebView) {}
    func webViewDidFinishLoad(_ webView: BrowserWebView) {}
    func webView(_ webView: BrowserWebView, didFailLoadWithError error: Error) {}
    func webView(_ webView: BrowserWebView, didUpdateProgress progress: Double) {}
    func webView(_ webView: BrowserWebView, didBlockPopupOrRedirect message: String) {}
}

@MainActor
final class BrowserWebView: UIView {
    weak var delegate: BrowserWebViewDelegate?

    private let shim: BrowserWebKitRuntimeShim
    private var lastRequest: URLRequest?
    private var lastTitle: String?
    private(set) var isLoading: Bool = false
    private(set) var cachedWebScale: CGFloat = 1.0
    private var hasCachedWebScale: Bool = false

    private var appliedBlocking: BlockingConfiguration?
    private var appliedScriptlets: String?
    private var appliedAdsOn: Bool?
    private var navigationInFlight: Bool = false
    private var pageFinishedAt: CFTimeInterval = 0
    private var lastTouchAt: CFTimeInterval = 0
    private var appLoadAt: CFTimeInterval = 0

    var userAgent: String? {
        didSet {
            shim.setCustomUserAgent(userAgent)
        }
    }

    var scalesPageToFit: Bool = false {
        didSet {
            applyPageScalingIfNeeded()
        }
    }

    var scrollView: UIScrollView? {
        shim.scrollView
    }

    var request: URLRequest? {
        if let url = shim.currentURL {
            return URLRequest(url: url)
        }
        return lastRequest
    }

    var title: String? {
        shim.title ?? lastTitle
    }

    var canGoBack: Bool {
        shim.canGoBack
    }

    var canGoForward: Bool {
        shim.canGoForward
    }

    var estimatedProgress: Double {
        shim.estimatedProgress
    }

    init(userAgent: String?, allowsInlineMediaPlayback: Bool = true) {
        self.userAgent = userAgent
        let userScripts = [
            BrowserDOMInteractionService.spatialNavigationEngineScript,
        ]
        self.shim = BrowserWebKitRuntimeShim(
            frame: .zero,
            userAgent: userAgent,
            allowsInlineMediaPlayback: allowsInlineMediaPlayback,
            userScripts: userScripts
        )
        super.init(frame: .zero)

        backgroundColor = .black
        shim.delegate = self

        if let runtimeView = shim.webView {
            runtimeView.frame = bounds
            runtimeView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            runtimeView.backgroundColor = .black
            addSubview(runtimeView)
        }

        CosmeticFilter.registerHandler(on: self)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalSelectPress),
            name: .browserGlobalSelectPressEnded,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleContentBlockerSettingsDidChange),
            name: .contentBlockerSettingsDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleGlobalSelectPress() {
        lastTouchAt = CACurrentMediaTime()
    }

    @objc private func handleContentBlockerSettingsDidChange() {
        appliedBlocking = nil
        appliedScriptlets = nil
        appliedAdsOn = nil
        if request != nil {
            reload()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shim.webView?.frame = bounds
        hasCachedWebScale = false
        applyPageScalingIfNeeded()
    }

    override var isUserInteractionEnabled: Bool {
        didSet {
            shim.webView?.isUserInteractionEnabled = isUserInteractionEnabled
            shim.scrollView?.isUserInteractionEnabled = isUserInteractionEnabled
        }
    }

    func loadRequest(_ request: URLRequest) {
        appLoadAt = CACurrentMediaTime()
        lastRequest = request
        shim.load(request)
    }

    func reload() {
        appLoadAt = CACurrentMediaTime()
        shim.reload()
    }

    func stopLoading() {
        shim.stopLoading()
    }

    func goBack() {
        appLoadAt = CACurrentMediaTime()
        shim.goBack()
    }

    func goForward() {
        appLoadAt = CACurrentMediaTime()
        shim.goForward()
    }

    /// Evaluates JavaScript asynchronously using Swift concurrency without blocking or pumping the run loop.
    @discardableResult
    func evaluateJavaScript(_ script: String) async -> String? {
        guard !script.isEmpty else { return nil }
        return await withCheckedContinuation { continuation in
            shim.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result)
            }
        }
    }

    /// Returns the ratio of UIKit view points to DOM CSS pixels, caching the result between layout/page changes.
    func webScale(forceRefresh: Bool = false) async -> CGFloat {
        if hasCachedWebScale && !forceRefresh && cachedWebScale > 0 {
            return cachedWebScale
        }
        guard let raw = await evaluateJavaScript("window.innerWidth"),
              let innerWidth = Double(raw),
              innerWidth > 0,
              bounds.width > 0 else {
            return cachedWebScale > 0 ? cachedWebScale : 1.0
        }
        let scale = bounds.width / CGFloat(innerWidth)
        if scale > 0 {
            cachedWebScale = scale
            hasCachedWebScale = true
        }
        return cachedWebScale
    }

    func pauseAllMediaPlayback() {
        shim.pauseAllNativeMediaPlayback()

        let pauseScript = """
        (function(){
            function safe(fn){ try { fn(); } catch (e) {} }
            var media = document.querySelectorAll('video,audio');
            for (var i = 0; i < media.length; i++) {
                var el = media[i];
                safe(function(){ el.pause(); });
                safe(function(){ el.autoplay = false; });
                safe(function(){ el.removeAttribute('autoplay'); });
            }
            var frames = document.querySelectorAll('iframe');
            for (var j = 0; j < frames.length; j++) {
                var src = String(frames[j].src || '').toLowerCase();
                if (!src) continue;
                safe(function(){
                    if (src.indexOf('youtube.com') !== -1 || src.indexOf('youtube-nocookie.com') !== -1) {
                        frames[j].contentWindow.postMessage(JSON.stringify({event:'command',func:'pauseVideo',args:''}), '*');
                    } else if (src.indexOf('vimeo.com') !== -1) {
                        frames[j].contentWindow.postMessage(JSON.stringify({method:'pause'}), '*');
                    }
                });
            }
        })();
        """
        Task { @MainActor [weak self] in
            await self?.evaluateJavaScript(pauseScript)
        }
    }

    func runtimeMediaPreferenceReport() -> String {
        shim.runtimeMediaPreferenceReport()
    }

    // MARK: - Content Blocking Wrappers

    func resetContentBlocking() {
        shim.resetContentBlocking()
    }

    func addUserScript(_ source: String, mainFrameOnly: Bool, contentWorld: String?) {
        shim.addUserScript(source, mainFrameOnly: mainFrameOnly, contentWorld: contentWorld)
    }

    @discardableResult
    func addContentRuleList(withIdentifier identifier: String) -> Bool {
        shim.addContentRuleList(withIdentifier: identifier)
    }

    @discardableResult
    func addMessageHandler(
        named name: String,
        contentWorld: String?,
        handler: @escaping (Any?, @escaping (Any?) -> Void) -> Void
    ) -> Bool {
        shim.addMessageHandler(named: name, contentWorld: contentWorld, handler: handler)
    }

    static func contentBlockingCapabilityReport() -> String {
        BrowserWebKitRuntimeShim.contentBlockingCapabilityReport()
    }

    static func compileRuleList(identifier: String, json: String) async -> (ok: Bool, error: String?) {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.compileRuleList(withIdentifier: identifier, json: json) { ok, error in
                continuation.resume(returning: (ok, error))
            }
        }
    }

    static func ruleListExists(identifier: String) async -> Bool {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.ruleListExists(withIdentifier: identifier) { exists in
                continuation.resume(returning: exists)
            }
        }
    }

    static func removeRuleList(identifier: String) async {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.removeRuleList(withIdentifier: identifier) {
                continuation.resume()
            }
        }
    }

    static func availableRuleListIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.availableRuleListIdentifiers { identifiers in
                continuation.resume(returning: identifiers)
            }
        }
    }

    private func applyPageScalingIfNeeded() {
        guard let scrollView = shim.scrollView, !scrollView.bounds.isEmpty else { return }

        var zoomValue: Double = 1.0
        if scalesPageToFit {
            let contentWidth = scrollView.contentSize.width
            let boundsWidth = scrollView.bounds.width
            if contentWidth > 1.0 && boundsWidth > 1.0 {
                zoomValue = Double(min(1.0, max(0.25, boundsWidth / contentWidth)))
            }
        }

        if shim.setPageZoom(zoomValue) {
            return
        }

        let script: String
        if zoomValue == 1.0 {
            script = "document.documentElement.style.zoom=''; document.body.style.zoom='';"
        } else {
            let formatted = String(format: "%.4f", zoomValue)
            script = "document.documentElement.style.zoom='\(formatted)'; document.body.style.zoom='\(formatted)';"
        }
        Task { @MainActor [weak self] in
            await self?.evaluateJavaScript(script)
        }
    }

    // MARK: - Async Cookie & Website Data Management

    static func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    static func cookieDataRepresentation() async -> Data? {
        let cookies = await allCookies()
        return try? NSKeyedArchiver.archivedData(withRootObject: cookies, requiringSecureCoding: false)
    }

    static func restoreCookies(from data: Data?) async {
        guard let data, !data.isEmpty else { return }
        let allowedClasses: [AnyClass] = [NSArray.self, HTTPCookie.self]
        guard let cookies = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: allowedClasses, from: data) as? [HTTPCookie],
              !cookies.isEmpty else {
            return
        }
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.setCookies(cookies) {
                continuation.resume()
            }
        }
    }

    static func clearCachedData() async {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.clearCachedData {
                continuation.resume()
            }
        }
    }

    static func clearCookies() async {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.clearCookies {
                continuation.resume()
            }
        }
    }

    static func resetWebsiteData() async {
        await withCheckedContinuation { continuation in
            BrowserWebKitRuntimeShim.resetWebsiteData {
                continuation.resume()
            }
        }
    }
}

// MARK: - BrowserWebKitRuntimeDelegate

extension BrowserWebView: BrowserWebKitRuntimeDelegate {
    private func applyContentBlockingIfNeeded(forHost host: String?) {
        let config = ContentBlocker.shared.configuration(host: host, original: false)
        let adsOn = ContentBlocker.shared.settings.isOn(.ads, host: host)
        let scriptlets = adsOn ? host.flatMap { CosmeticEngine.shared.scriptlets(forHost: $0) } : nil

        if config == appliedBlocking && scriptlets == appliedScriptlets && adsOn == appliedAdsOn {
            return
        }
        appliedBlocking = config
        appliedScriptlets = scriptlets
        appliedAdsOn = adsOn

        ContentBlocker.shared.apply(config, to: self)
        if adsOn {
            CosmeticFilter.addScript(to: self)
            BuiltInScriptlets.addScript(to: self)
            if let scriptlets {
                addUserScript(scriptlets, mainFrameOnly: true, contentWorld: nil)
            }
        }
    }

    nonisolated func runtimeWebViewShouldAllowNavigationRequest(
        _ request: URLRequest?,
        navigationType: Int,
        isMainFrame: Bool
    ) -> Bool {
        MainActor.assumeIsolated {
            if isMainFrame, let targetURL = request?.url {
                // WKNavigationTypeOther == -1
                if navigationType == -1,
                   ContentBlocker.shared.settings.isOn(.ads, host: shim.currentURL?.host),
                   PopupBlocking.blocksRedirect(
                       from: shim.currentURL,
                       to: targetURL,
                       navigationInFlight: navigationInFlight,
                       pageFinishedAt: pageFinishedAt,
                       lastTouchAt: lastTouchAt,
                       appLoadAt: appLoadAt
                   ) {
                    delegate?.webView(self, didBlockPopupOrRedirect: "Redirect blocked")
                    return false
                }
                applyContentBlockingIfNeeded(forHost: targetURL.host)
            }

            let shouldAllow = delegate?.webView(self, shouldStartLoadWith: request, navigationType: navigationType) ?? true
            if shouldAllow && isMainFrame, let request {
                lastRequest = request
            }
            return shouldAllow
        }
    }

    nonisolated func runtimeWebViewDidRequestNewTab(with request: URLRequest?, navigationType: Int) {
        MainActor.assumeIsolated {
            if let targetURL = request?.url {
                let openerHost = shim.currentURL?.host
                if ContentBlocker.shared.blocksPopup(targetURL, openerHost: openerHost) {
                    delegate?.webView(self, didBlockPopupOrRedirect: "Popup blocked")
                    return
                }
                // WKNavigationTypeLinkActivated == 0
                if ContentBlocker.shared.settings.isOn(.ads, host: openerHost),
                   PopupBlocking.blocksPopup(
                       linkTapped: navigationType == 0,
                       from: shim.currentURL,
                       to: targetURL,
                       sized: false
                   ) {
                    delegate?.webView(self, didBlockPopupOrRedirect: "Popup blocked")
                    return
                }
            }

            let handled = delegate?.webView(self, shouldCreateNewTabWith: request, navigationType: navigationType) ?? false
            if !handled, let request {
                let shouldAllow = delegate?.webView(self, shouldStartLoadWith: request, navigationType: navigationType) ?? true
                if shouldAllow {
                    loadRequest(request)
                }
            }
        }
    }

    nonisolated func runtimeWebViewDidStartNavigation() {
        MainActor.assumeIsolated {
            isLoading = true
            navigationInFlight = true
            delegate?.webViewDidStartLoad(self)
        }
    }

    nonisolated func runtimeWebViewDidFinishNavigation() {
        MainActor.assumeIsolated {
            isLoading = false
            navigationInFlight = false
            pageFinishedAt = CACurrentMediaTime()
            lastTitle = shim.title
            lastRequest = request
            hasCachedWebScale = false
            applyPageScalingIfNeeded()
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.webScale(forceRefresh: true)
            }
            delegate?.webViewDidFinishLoad(self)
        }
    }

    nonisolated func runtimeWebViewDidFailNavigation(withError error: Error) {
        MainActor.assumeIsolated {
            isLoading = false
            navigationInFlight = false
            delegate?.webView(self, didFailLoadWithError: error)
        }
    }

    nonisolated func runtimeWebViewWebContentProcessDidTerminate() {
        MainActor.assumeIsolated {
            isLoading = false
            navigationInFlight = false
        }
    }

    nonisolated func runtimeWebViewDidUpdateEstimatedProgress(_ progress: Double) {
        MainActor.assumeIsolated {
            delegate?.webView(self, didUpdateProgress: progress)
        }
    }
}
