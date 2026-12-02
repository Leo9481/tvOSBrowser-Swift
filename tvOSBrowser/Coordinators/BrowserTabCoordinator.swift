import UIKit

@MainActor
protocol BrowserTabCoordinatorHost: AnyObject {
    func browserTabCoordinatorPresentViewController(_ viewController: UIViewController)
    func browserTabCoordinatorUpdateTextFontSize()
    func browserTabCoordinatorIsCursorModeEnabled() -> Bool
    func browserTabCoordinatorIsTabOverviewVisible() -> Bool
}

@MainActor
final class BrowserTabCoordinator {
    private static let thumbnailStagingOffset: CGFloat = 4096.0

    private weak var host: BrowserTabCoordinatorHost?
    private let viewModel: BrowserViewModel
    private let preferencesStore: BrowserPreferencesStore
    private let navigationService: BrowserNavigationService
    private let sessionStore: BrowserSessionStore
    private weak var browserContainerView: UIView?
    private weak var rootView: UIView?
    private weak var topMenuView: BrowserTopBarView?
    private weak var cursorView: UIImageView?
    private weak var manualScrollPanRecognizer: UIPanGestureRecognizer?
    private weak var webViewDelegate: BrowserWebViewDelegate?
    private let scrollViewAllowBounces: Bool

    private var webViewsByTabID: [String: BrowserWebView] = [:]
    private var thumbnailStagingView: UIView?
    private(set) var activeWebView: BrowserWebView?

    init(
        host: BrowserTabCoordinatorHost,
        viewModel: BrowserViewModel,
        preferencesStore: BrowserPreferencesStore,
        navigationService: BrowserNavigationService,
        sessionStore: BrowserSessionStore,
        browserContainerView: UIView,
        rootView: UIView,
        topMenuView: BrowserTopBarView,
        cursorView: UIImageView,
        manualScrollPanRecognizer: UIPanGestureRecognizer,
        webViewDelegate: BrowserWebViewDelegate,
        scrollViewAllowBounces: Bool = true
    ) {
        self.host = host
        self.viewModel = viewModel
        self.preferencesStore = preferencesStore
        self.navigationService = navigationService
        self.sessionStore = sessionStore
        self.browserContainerView = browserContainerView
        self.rootView = rootView
        self.topMenuView = topMenuView
        self.cursorView = cursorView
        self.manualScrollPanRecognizer = manualScrollPanRecognizer
        self.webViewDelegate = webViewDelegate
        self.scrollViewAllowBounces = scrollViewAllowBounces
        self.preferencesStore.ensureUserAgentConsistency()
        ensureThumbnailStagingView()
    }

    var activeTab: BrowserTabViewModel? {
        viewModel.activeTab
    }

    var requestURL: String {
        get { activeTab?.requestURL ?? "" }
        set { activeTab?.requestURL = newValue }
    }

    var previousURL: String {
        get { activeTab?.previousURL ?? "" }
        set { activeTab?.previousURL = newValue }
    }

    var topNavigationVisible: Bool {
        viewModel.topNavigationBarVisible
    }

    var topMenuBrowserOffset: CGFloat {
        topNavigationVisible ? (topMenuView?.frame.height ?? BrowserTopBarView.barHeight) : 0.0
    }

    func setTopNavigationVisible(_ visible: Bool) {
        viewModel.topNavigationBarVisible = visible
        topMenuView?.isHidden = !visible
        updateTopNavAndWebView()
    }

    func updateTopNavAndWebView() {
        guard let activeWebView, let rootView else { return }
        if topNavigationVisible {
            let offset = topMenuBrowserOffset
            activeWebView.frame = CGRect(
                x: rootView.bounds.origin.x,
                y: rootView.bounds.origin.y + offset,
                width: rootView.bounds.width,
                height: rootView.bounds.height - offset
            )
        } else {
            activeWebView.frame = rootView.bounds
        }
    }

    private func thumbnailViewportSize() -> CGSize {
        let width = rootView?.bounds.width ?? 1920
        let height = (rootView?.bounds.height ?? 1080) - topMenuBrowserOffset
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    private func ensureThumbnailStagingView() {
        guard thumbnailStagingView == nil, let rootView else { return }
        let size = thumbnailViewportSize()
        let staging = UIView(frame: CGRect(x: Self.thumbnailStagingOffset, y: 0, width: size.width, height: size.height))
        staging.backgroundColor = .clear
        staging.isUserInteractionEnabled = false
        staging.clipsToBounds = true
        rootView.addSubview(staging)
        thumbnailStagingView = staging
    }

    private func updateThumbnailStagingViewFrame() {
        ensureThumbnailStagingView()
        let size = thumbnailViewportSize()
        thumbnailStagingView?.frame = CGRect(x: Self.thumbnailStagingOffset, y: 0, width: size.width, height: size.height)
    }

    private func parkWebViewForThumbnailing(_ webView: BrowserWebView) {
        updateThumbnailStagingViewFrame()
        webView.isUserInteractionEnabled = false
        webView.scrollView?.isScrollEnabled = false
        webView.scrollView?.bounces = scrollViewAllowBounces
        if let staging = thumbnailStagingView, webView.superview !== staging {
            webView.removeFromSuperview()
            staging.addSubview(webView)
            webView.frame = staging.bounds
        }
    }

    private func isWebViewStaged(_ webView: BrowserWebView) -> Bool {
        thumbnailStagingView != nil && webView.superview === thumbnailStagingView
    }

    private func createConfiguredWebView() -> BrowserWebView {
        let webView = BrowserWebView(userAgent: preferencesStore.userAgent, allowsInlineMediaPlayback: true)
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.clipsToBounds = false
        webView.delegate = webViewDelegate
        webView.layoutMargins = .zero
        webView.isOpaque = false
        webView.backgroundColor = .black

        if let scrollView = webView.scrollView {
            scrollView.layoutMargins = .zero
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.contentOffset = .zero
            scrollView.contentInset = .zero
            scrollView.clipsToBounds = false
            scrollView.backgroundColor = .black
            scrollView.bounces = scrollViewAllowBounces
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleWebViewPanGesture(_:)))
            scrollView.isScrollEnabled = false
        }

        let scaleFit = preferencesStore.scalePagesToFit
        webView.scalesPageToFit = scaleFit
        webView.contentMode = scaleFit ? .scaleAspectFit : .scaleToFill
        webView.isUserInteractionEnabled = false
        return webView
    }

    func refreshActiveTabUI() {
        guard let tab = activeTab else {
            topMenuView?.urlLabel.text = ""
            topMenuView?.updateNavigationAvailability(canGoBack: false, canGoForward: false, tabCount: viewModel.tabs.count)
            return
        }

        let currentURL = !tab.urlString.isEmpty ? tab.urlString : (activeWebView?.request?.url?.absoluteString ?? "")
        topMenuView?.urlLabel.text = !currentURL.isEmpty ? currentURL : "New Tab"
        topMenuView?.updateNavigationAvailability(
            canGoBack: activeWebView?.canGoBack ?? false,
            canGoForward: activeWebView?.canGoForward ?? false,
            tabCount: viewModel.tabs.count
        )

        if activeWebView?.request != nil {
            host?.browserTabCoordinatorUpdateTextFontSize()
        }
    }

    func restoreInitialStateOrCreateFirstTab() {
        topMenuView?.isHidden = !viewModel.topNavigationBarVisible
        if !sessionStore.restoreSession(into: viewModel) {
            createNewTab(loadingHomePage: false)
            return
        }
        initWebView()
        refreshActiveTabUI()
    }

    func webViewDidAppear() {
        if let savedRequest = sessionStore.consumeSavedURLToReopenRequest(using: navigationService) {
            activeWebView?.loadRequest(savedRequest)
        } else if activeWebView?.request == nil {
            loadStoredContent(for: activeTab, webView: activeWebView, fallbackToHomePage: true)
        }
    }

    func loadHomePage() {
        if let request = navigationService.homePageRequest() {
            activeWebView?.loadRequest(request)
        }
    }

    func initWebView() {
        topMenuView?.isHidden = !viewModel.topNavigationBarVisible
        guard let tab = viewModel.ensureActiveTab() else { return }

        let webView: BrowserWebView
        if let existing = webViewsByTabID[tab.identifier] {
            webView = existing
        } else {
            webView = createConfiguredWebView()
            webViewsByTabID[tab.identifier] = webView
        }
        activeWebView = webView
        attachActiveWebView()
    }

    private func attachActiveWebView() {
        guard let tab = activeTab, let activeWV = webViewsByTabID[tab.identifier] else { return }

        updateThumbnailStagingViewFrame()
        for candidate in viewModel.tabs {
            guard let candidateWV = webViewsByTabID[candidate.identifier], candidateWV !== activeWV else { continue }
            parkWebViewForThumbnailing(candidateWV)
        }

        activeWebView = activeWV
        topMenuView?.loadingSpinner.stopAnimating()
        topMenuView?.setLoadingProgress(activeWV.isLoading ? activeWV.estimatedProgress : 0.0)
        activeWV.removeFromSuperview()
        browserContainerView?.addSubview(activeWV)
        updateTopNavAndWebView()

        if let scrollView = activeWV.scrollView {
            scrollView.setNeedsLayout()
            scrollView.layoutIfNeeded()
            scrollView.bounces = scrollViewAllowBounces
        }
        rootView?.setNeedsLayout()
        rootView?.layoutIfNeeded()

        let allowWeb = !(host?.browserTabCoordinatorIsCursorModeEnabled() ?? false) &&
                       !(host?.browserTabCoordinatorIsTabOverviewVisible() ?? false)
        activeWV.scrollView?.isScrollEnabled = allowWeb
        activeWV.isUserInteractionEnabled = allowWeb
        manualScrollPanRecognizer?.isEnabled = allowWeb

        refreshActiveTabUI()
    }

    private func updateStoredScrollOffset(for tab: BrowserTabViewModel?) {
        guard let tab, let webView = webViewsByTabID[tab.identifier], let scrollView = webView.scrollView else { return }
        tab.savedScrollOffset = scrollView.contentOffset
        tab.hasSavedScrollOffset = true
    }

    func persistSession() {
        for tab in viewModel.tabs {
            updateStoredScrollOffset(for: tab)
        }
        sessionStore.saveSession(for: viewModel)
    }

    private func loadStoredContent(for tab: BrowserTabViewModel?, webView: BrowserWebView?, fallbackToHomePage: Bool) {
        guard let webView else { return }
        let urlString = !(tab?.urlString.isEmpty ?? true) ? (tab?.urlString ?? "") : (tab?.requestURL ?? "")
        if !urlString.isEmpty, let request = navigationService.request(forURLString: urlString) {
            webView.loadRequest(request)
            return
        }
        if fallbackToHomePage, let homeRequest = navigationService.homePageRequest() {
            webView.loadRequest(homeRequest)
        }
    }

    private func restoreSavedScrollOffset(for tab: BrowserTabViewModel, webView: BrowserWebView) {
        guard tab.needsScrollRestore, tab.hasSavedScrollOffset, let scrollView = webView.scrollView else { return }
        let saved = tab.savedScrollOffset
        tab.needsScrollRestore = false

        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView else { return }
            scrollView.layoutIfNeeded()
            let maxX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
            let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
            let clamped = CGPoint(x: min(max(saved.x, 0), maxX), y: min(max(saved.y, 0), maxY))
            scrollView.setContentOffset(clamped, animated: false)
            tab.savedScrollOffset = clamped
            tab.hasSavedScrollOffset = true
            self.captureSnapshot(for: tab)
            self.persistSession()
        }
    }

    func captureSnapshot(for tab: BrowserTabViewModel?) {
        guard let tab else { return }
        if !tab.needsScrollRestore {
            updateStoredScrollOffset(for: tab)
        }
        guard let webView = webViewsByTabID[tab.identifier], !webView.bounds.isEmpty else { return }

        if webView.superview === thumbnailStagingView, let stagingBounds = thumbnailStagingView?.bounds {
            webView.frame = stagingBounds
        }
        webView.layoutIfNeeded()

        // Downscale thumbnail to 0.5x to keep memory low across multiple tabs.
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 0.5
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: webView.bounds, format: format)
        tab.snapshotImage = renderer.image { _ in
            webView.drawHierarchy(in: webView.bounds, afterScreenUpdates: false)
        }
    }

    func captureSnapshotForCurrentTab() {
        captureSnapshot(for: activeTab)
    }

    func prepareTabOverviewThumbnails() {
        updateThumbnailStagingViewFrame()
        for tab in viewModel.tabs {
            if tab === activeTab {
                captureSnapshot(for: tab)
                continue
            }
            let webView: BrowserWebView
            if let existing = webViewsByTabID[tab.identifier] {
                webView = existing
            } else {
                webView = createConfiguredWebView()
                webViewsByTabID[tab.identifier] = webView
            }
            parkWebViewForThumbnailing(webView)
            if webView.request == nil {
                loadStoredContent(for: tab, webView: webView, fallbackToHomePage: false)
            } else {
                captureSnapshot(for: tab)
            }
        }
    }

    private func showMaxTabsAlert() {
        let alert = UIAlertController(
            title: "Maximum Tabs Reached",
            message: "This build keeps up to \(BrowserViewModel.maximumTabCount) tabs open at once.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Dismiss", style: .cancel))
        host?.browserTabCoordinatorPresentViewController(alert)
    }

    func createNewTab(loadingHomePage: Bool) {
        guard viewModel.addTab() != nil else {
            showMaxTabsAlert()
            return
        }
        initWebView()
        refreshActiveTabUI()
        if let cursorView {
            rootView?.bringSubviewToFront(cursorView)
        }
        if loadingHomePage {
            loadHomePage()
        }
        persistSession()
    }

    @discardableResult
    func createNewTab(with request: URLRequest) -> Bool {
        guard request.url != nil else { return false }
        captureSnapshot(for: activeTab)
        guard viewModel.addTab() != nil else {
            showMaxTabsAlert()
            return false
        }
        initWebView()
        refreshActiveTabUI()
        if let cursorView {
            rootView?.bringSubviewToFront(cursorView)
        }
        activeWebView?.loadRequest(request)
        persistSession()
        return true
    }

    func switchToTab(at index: Int) {
        guard viewModel.tabs.indices.contains(index) else { return }
        captureSnapshot(for: activeTab)
        viewModel.switchToTab(at: index)
        initWebView()
        if let cursorView {
            rootView?.bringSubviewToFront(cursorView)
        }
        if activeWebView?.request == nil {
            loadStoredContent(for: activeTab, webView: activeWebView, fallbackToHomePage: true)
        }
        persistSession()
    }

    func closeTab(at index: Int) {
        guard viewModel.tabs.indices.contains(index) else { return }
        let closingActive = (index == viewModel.activeTabIndex)
        let tab = viewModel.tabs[index]
        webViewsByTabID[tab.identifier]?.pauseAllMediaPlayback()
        webViewsByTabID[tab.identifier]?.removeFromSuperview()
        webViewsByTabID.removeValue(forKey: tab.identifier)
        viewModel.removeTab(at: index)

        if viewModel.tabs.isEmpty {
            createNewTab(loadingHomePage: true)
            return
        }
        if closingActive {
            initWebView()
            if activeWebView?.request == nil {
                loadStoredContent(for: activeTab, webView: activeWebView, fallbackToHomePage: true)
            }
        }
        refreshActiveTabUI()
        persistSession()
    }

    func recreateActiveWebViewPreservingCurrentURL() {
        guard let tab = activeTab else { return }
        let currentURL = activeWebView?.request?.url?.absoluteString ?? ""
        webViewsByTabID[tab.identifier]?.removeFromSuperview()
        webViewsByTabID.removeValue(forKey: tab.identifier)
        tab.requestURL = currentURL
        tab.previousURL = ""
        tab.urlString = currentURL
        initWebView()

        if !currentURL.isEmpty, let request = navigationService.request(forURLString: currentURL) {
            activeWebView?.loadRequest(request)
        } else {
            loadHomePage()
        }
        persistSession()
    }

    @objc private func handleWebViewPanGesture(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed else { return }
        guard let scrollView = recognizer.view as? UIScrollView, scrollView === activeWebView?.scrollView else { return }
        persistSession()
    }

    private func isPrimaryDocumentRequest(_ request: URLRequest?) -> Bool {
        guard let requestURL = request?.url else { return false }
        guard let mainDocURL = request?.mainDocumentURL else { return true }
        return requestURL == mainDocURL
    }

    func tab(for webView: BrowserWebView) -> BrowserTabViewModel? {
        viewModel.tabs.first { webViewsByTabID[$0.identifier] === webView }
    }

    func prepareTab(for request: URLRequest?, webView: BrowserWebView) {
        guard let tab = tab(for: webView), isPrimaryDocumentRequest(request) else { return }
        let requestURLString = request?.url?.absoluteString ?? ""
        if !tab.urlString.isEmpty && tab.urlString != requestURLString {
            tab.savedScrollOffset = .zero
            tab.hasSavedScrollOffset = false
            tab.needsScrollRestore = false
        }
        tab.requestURL = requestURLString
    }

    func webViewDidStartLoad(_ webView: BrowserWebView) {
        guard let tab = tab(for: webView) else { return }
        if tab === activeTab && tab.previousURL != tab.requestURL {
            topMenuView?.loadingSpinner.startAnimating()
        }
        tab.previousURL = tab.requestURL
    }

    func webViewDidUpdateProgress(_ progress: Double, webView: BrowserWebView) {
        guard tab(for: webView) === activeTab else { return }
        topMenuView?.setLoadingProgress(progress)
    }

    func webViewDidFinishLoad(_ webView: BrowserWebView) async {
        guard let tab = tab(for: webView) else { return }
        if tab === activeTab {
            topMenuView?.loadingSpinner.stopAnimating()
            topMenuView?.setLoadingProgress(1.0)
        }

        let jsTitle = await webView.evaluateJavaScript("document.title")
        let pageTitle = (jsTitle?.isEmpty == false) ? jsTitle : webView.title
        let currentURL = webView.request?.url?.absoluteString ?? ""
        navigationService.updateTab(tab, pageTitle: pageTitle, currentURLString: currentURL)

        if tab === activeTab {
            refreshActiveTabUI()
        } else if isWebViewStaged(webView) {
            webView.pauseAllMediaPlayback()
        }

        restoreSavedScrollOffset(for: tab, webView: webView)
        if !tab.needsScrollRestore {
            captureSnapshot(for: tab)
            persistSession()
        }
    }
}
