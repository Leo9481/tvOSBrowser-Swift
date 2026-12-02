import UIKit

@MainActor
final class BrowserViewController: UIViewController {
    private let browserContainerView = UIView()
    private let topMenuView = BrowserTopBarView()
    private let statusOverlayView = BrowserStatusOverlayView()

    private let preferencesStore = BrowserPreferencesStore()
    private let viewModel = BrowserViewModel()
    private let domInteractionService = BrowserDOMInteractionService()
    private let sessionStore = BrowserSessionStore()

    private var navigationService: BrowserNavigationService!
    private var menuCoordinator: BrowserMenuCoordinator!
    private var remoteInputController: BrowserRemoteInputController!
    private var videoPlaybackCoordinator: BrowserVideoPlaybackCoordinator!
    private var tabCoordinator: BrowserTabCoordinator!
    private var tabOverviewController: BrowserTabOverviewController!
    private var pageActionCoordinator: BrowserPageActionCoordinator!

    private var displayedHintsOnLaunch = false
    private var isTopBarFocusActive = false

    override func viewDidLoad() {
        super.viewDidLoad()
        UIApplication.shared.isIdleTimerDisabled = true
        definesPresentationContext = true
        view.backgroundColor = .black

        setupLayout()
        setupCoordinators()
        registerNotifications()
        tabCoordinator.restoreInitialStateOrCreateFirstTab()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        remoteInputController.refreshInteractionState()
        tabCoordinator.webViewDidAppear()
        if !preferencesStore.dontShowHintsOnLaunch && !displayedHintsOnLaunch {
            showHintsAlert()
        }
        displayedHintsOnLaunch = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tabCoordinator?.updateTopNavAndWebView()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Setup

    private func setupLayout() {
        browserContainerView.translatesAutoresizingMaskIntoConstraints = false
        browserContainerView.backgroundColor = .black
        view.addSubview(browserContainerView)

        topMenuView.translatesAutoresizingMaskIntoConstraints = false
        topMenuView.delegate = self
        view.addSubview(topMenuView)

        statusOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusOverlayView)

        NSLayoutConstraint.activate([
            browserContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            browserContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            browserContainerView.topAnchor.constraint(equalTo: view.topAnchor),
            browserContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topMenuView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topMenuView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topMenuView.topAnchor.constraint(equalTo: view.topAnchor),
            topMenuView.heightAnchor.constraint(equalToConstant: BrowserTopBarView.barHeight),

            statusOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            statusOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupCoordinators() {
        preferencesStore.ensureUserAgentConsistency()
        viewModel.topNavigationBarVisible = preferencesStore.topNavigationBarVisible
        viewModel.textFontSize = preferencesStore.textFontSize
        viewModel.fullscreenVideoPlaybackEnabled = preferencesStore.fullscreenVideoPlaybackEnabled

        navigationService = BrowserNavigationService(preferencesStore: preferencesStore)
        menuCoordinator = BrowserMenuCoordinator(host: self, preferencesStore: preferencesStore)
        remoteInputController = BrowserRemoteInputController(host: self, rootView: view)

        view.insertSubview(remoteInputController.highlightView, belowSubview: topMenuView)
        view.addSubview(remoteInputController.cursorView)
        view.bringSubviewToFront(statusOverlayView)

        videoPlaybackCoordinator = BrowserVideoPlaybackCoordinator(
            host: self,
            domInteractionService: domInteractionService
        )
        tabCoordinator = BrowserTabCoordinator(
            host: self,
            viewModel: viewModel,
            preferencesStore: preferencesStore,
            navigationService: navigationService,
            sessionStore: sessionStore,
            browserContainerView: browserContainerView,
            rootView: view,
            topMenuView: topMenuView,
            cursorView: remoteInputController.cursorView,
            manualScrollPanRecognizer: remoteInputController.manualScrollPanRecognizer,
            webViewDelegate: self,
            scrollViewAllowBounces: true
        )
        tabOverviewController = BrowserTabOverviewController(host: self, viewModel: viewModel)
        pageActionCoordinator = BrowserPageActionCoordinator(
            host: self,
            domInteractionService: domInteractionService,
            navigationService: navigationService,
            videoPlaybackCoordinator: videoPlaybackCoordinator
        )
    }

    private func registerNotifications() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleAppDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(handlePersistSession), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(handlePersistSession), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(handlePersistSession), name: UIApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(handleGlobalSelectPressEnded), name: .browserGlobalSelectPressEnded, object: nil)
        center.addObserver(self, selector: #selector(handleGlobalDPadPressEnded(_:)), name: .browserGlobalDPadPressEnded, object: nil)
    }

    @objc private func handleAppDidBecomeActive() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    @objc private func handlePersistSession() {
        tabCoordinator.persistSession()
    }

    @objc private func handleGlobalSelectPressEnded() {
        remoteInputController.handleGlobalSelectPressEndedNotification()
    }

    @objc private func handleGlobalDPadPressEnded(_ notification: Notification) {
        guard let rawType = (notification.userInfo?["type"] as? NSNumber)?.intValue,
              let pressType = UIPress.PressType(rawValue: rawType) else {
            return
        }
        remoteInputController.handleGlobalDPadPressEnded(type: pressType)
    }

    // MARK: - Helpers

    private var activeWebView: BrowserWebView? {
        tabCoordinator?.activeWebView
    }

    private var canActivateTopBarFocusMode: Bool {
        presentedViewController == nil &&
        !tabOverviewController.isVisible &&
        viewModel.topNavigationBarVisible &&
        !topMenuView.isHidden
    }

    private func activateTopBarFocusMode() {
        guard canActivateTopBarFocusMode, !isTopBarFocusActive else { return }
        isTopBarFocusActive = true
        topMenuView.setFocusModeActive(true)
        remoteInputController.refreshInteractionState()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    private func deactivateTopBarFocusMode() {
        guard isTopBarFocusActive else { return }
        isTopBarFocusActive = false
        topMenuView.setFocusModeActive(false)
        remoteInputController.refreshInteractionState()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if isTopBarFocusActive, let item = topMenuView.preferredFocusItem {
            return [item]
        }
        return super.preferredFocusEnvironments
    }

    private func performTopBarAction(_ action: BrowserTopBarAction) {
        deactivateTopBarFocusMode()
        switch action {
        case .back:
            if activeWebView?.canGoBack == true {
                activeWebView?.goBack()
            }
        case .refresh:
            activeWebView?.reload()
        case .forward:
            if activeWebView?.canGoForward == true {
                activeWebView?.goForward()
            }
        case .home:
            tabCoordinator.loadHomePage()
        case .tabs:
            browserShowTabOverview()
        case .url:
            showInputURLorSearchGoogle()
        case .fullscreen:
            if viewModel.topNavigationBarVisible {
                let alert = UIAlertController(
                    title: "Hide Top Navigation Bar?",
                    message: "You can still open the side menu by double-pressing the Play/Pause button.",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                alert.addAction(UIAlertAction(title: "Hide Bar", style: .destructive) { [weak self] _ in
                    self?.browserHideTopNav()
                })
                browserPresentViewController(alert)
            } else {
                browserShowTopNav()
            }
        case .menu:
            deactivateTopBarFocusMode()
            menuCoordinator.showAdvancedMenu()
        }
    }

    private func updateTextFontSize() {
        guard let webView = activeWebView else { return }
        let size = viewModel.textFontSize
        guard size != BrowserViewModel.defaultTextFontSize else {
            let resetScript = """
            (function(){
                if (document.documentElement) { document.documentElement.style.removeProperty('-webkit-text-size-adjust'); document.documentElement.style.removeProperty('text-size-adjust'); }
                if (document.body) { document.body.style.removeProperty('-webkit-text-size-adjust'); document.body.style.removeProperty('text-size-adjust'); }
                var els = document.querySelectorAll('[data-browser-original-font-size]');
                for (var i = 0; i < els.length; i++) {
                    els[i].style.removeProperty('font-size');
                    els[i].removeAttribute('data-browser-original-font-size');
                }
            })();
            """
            Task { @MainActor in await webView.evaluateJavaScript(resetScript) }
            return
        }

        let script = """
        (function(){
            var value='\(size)%';
            var multiplier=\(size)/100;
            if (document.documentElement && document.documentElement.style) {
                document.documentElement.style.setProperty('-webkit-text-size-adjust', value, 'important');
                document.documentElement.style.setProperty('text-size-adjust', value, 'important');
            }
            if (document.body && document.body.style) {
                document.body.style.setProperty('-webkit-text-size-adjust', value, 'important');
                document.body.style.setProperty('text-size-adjust', value, 'important');
            }
            if (!document.body || !window.getComputedStyle) { return value; }
            var elements = document.querySelectorAll('body, body *');
            for (var i = 0; i < elements.length; i++) {
                var el = elements[i];
                if (!el || !el.tagName) { continue; }
                var tag = el.tagName.toLowerCase();
                if (tag === 'script' || tag === 'style' || tag === 'noscript') { continue; }
                var orig = el.getAttribute('data-browser-original-font-size');
                if (!orig) {
                    var computed = window.getComputedStyle(el).fontSize || '';
                    if (computed.indexOf('px') === -1) { continue; }
                    var parsed = parseFloat(computed);
                    if (!isFinite(parsed) || parsed <= 0) { continue; }
                    orig = String(parsed);
                    el.setAttribute('data-browser-original-font-size', orig);
                }
                var base = parseFloat(orig);
                if (!isFinite(base) || base <= 0) { continue; }
                el.style.setProperty('font-size', (base * multiplier) + 'px', 'important');
            }
            return value;
        })()
        """
        Task { @MainActor in await webView.evaluateJavaScript(script) }
    }

    private func showInputURLorSearchGoogle() {
        let currentURL = activeWebView?.request?.url?.absoluteString ?? ""
        let alert = UIAlertController(
            title: "Enter URL or Search",
            message: nil,
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.keyboardType = .URL
            textField.placeholder = "Enter website URL or search terms"
            textField.text = currentURL
            textField.textColor = .label
            textField.clearButtonMode = .whileEditing
            textField.returnKeyType = .go
        }

        alert.addAction(UIAlertAction(title: "Go / Search", style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text else { return }
            if let request = self.navigationService.request(forSmartInput: text) {
                self.activeWebView?.loadRequest(request)
            }
        })
        alert.addAction(UIAlertAction(title: "Search Google", style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text else { return }
            if let request = self.navigationService.googleSearchRequest(forQuery: text) {
                self.activeWebView?.loadRequest(request)
            }
        })
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }

    private func requestQuickMenu() {
        let alert = UIAlertController(title: "Quick Menu", message: nil, preferredStyle: .alert)
        if activeWebView?.canGoForward == true {
            alert.addAction(UIAlertAction(title: "Go Forward", style: .default) { [weak self] _ in
                self?.activeWebView?.goForward()
            })
        }
        alert.addAction(UIAlertAction(title: "Enter URL or Search", style: .default) { [weak self] _ in
            self?.showInputURLorSearchGoogle()
        })
        if let url = activeWebView?.request?.url?.absoluteString, !url.isEmpty {
            alert.addAction(UIAlertAction(title: "Reload Page", style: .default) { [weak self] _ in
                self?.tabCoordinator.previousURL = ""
                self?.activeWebView?.reload()
            })
        }
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }

    private func showHintsAlert() {
        let alert = UIAlertController(
            title: "Usage Guide",
            message: """
            D-Pad Navigation (default): Use the arrows to jump smoothly between links, buttons, and inputs with smart spatial focus. Press Select to activate the outlined item. Press Up at the top of a page to focus the top bar.

            Hold Play/Pause to switch between D-Pad Navigation and Cursor Mode.

            Cursor Mode: Use the touch surface or arrows to move the pointer (hold to accelerate or edge-scroll) and Select to click.

            Press Menu to go back (or exit on the root page).
            Double-press Play/Pause to open the Side Menu.
            """,
            preferredStyle: .alert
        )
        if preferencesStore.dontShowHintsOnLaunch {
            alert.addAction(UIAlertAction(title: "Always Show On Launch", style: .destructive) { [weak self] _ in
                self?.preferencesStore.dontShowHintsOnLaunch = false
            })
        } else {
            alert.addAction(UIAlertAction(title: "Don't Show This Again", style: .destructive) { [weak self] _ in
                self?.preferencesStore.dontShowHintsOnLaunch = true
            })
        }
        alert.addAction(UIAlertAction(title: "Dismiss", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Presses & Touches

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        remoteInputController.handlePressesBegan(presses, with: event)
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if remoteInputController.handlePressesEnded(presses, with: event) {
            return
        }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        remoteInputController.handlePressesCancelled(presses, with: event)
        super.pressesCancelled(presses, with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if remoteInputController.handleTouchesBegan(touches, with: event) { return }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if remoteInputController.handleTouchesMoved(touches, with: event) { return }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        remoteInputController.handleTouchesEnded()
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        remoteInputController.handleTouchesEnded()
        super.touchesCancelled(touches, with: event)
    }
}

// MARK: - BrowserTopBarViewDelegate

extension BrowserViewController: BrowserTopBarViewDelegate {
    func browserTopBarView(_ topBarView: BrowserTopBarView, didTrigger action: BrowserTopBarAction) {
        performTopBarAction(action)
    }
}

// MARK: - BrowserMenuCoordinatorHost

extension BrowserViewController: BrowserMenuCoordinatorHost {
    var browserWebView: BrowserWebView? { activeWebView }

    var browserPreviousURL: String {
        get { tabCoordinator.previousURL }
        set { tabCoordinator.previousURL = newValue }
    }

    var browserTextFontSize: Int {
        get { viewModel.textFontSize }
        set {
            viewModel.textFontSize = newValue
            preferencesStore.textFontSize = viewModel.textFontSize
        }
    }

    var browserTopMenuShowing: Bool { viewModel.topNavigationBarVisible }

    var browserFullscreenVideoPlaybackEnabled: Bool {
        get { viewModel.fullscreenVideoPlaybackEnabled }
        set {
            viewModel.fullscreenVideoPlaybackEnabled = newValue
            preferencesStore.fullscreenVideoPlaybackEnabled = newValue
        }
    }

    var browserIsCursorModeEnabled: Bool { remoteInputController.isCursorModeEnabled }

    func browserPresentViewController(_ viewController: UIViewController) {
        deactivateTopBarFocusMode()
        present(viewController, animated: true)
    }

    func browserLoadHomePage() { tabCoordinator.loadHomePage() }
    func browserShowHints() { showHintsAlert() }

    func browserShowTabOverview() {
        deactivateTopBarFocusMode()
        tabCoordinator.prepareTabOverviewThumbnails()
        tabOverviewController.show()
    }

    func browserCreateNewTab(loadingHomePage: Bool) {
        tabCoordinator.createNewTab(loadingHomePage: loadingHomePage)
        statusOverlayView.showToast("New Tab Opened")
    }

    func browserHideTopNav() {
        deactivateTopBarFocusMode()
        viewModel.topNavigationBarVisible = false
        preferencesStore.topNavigationBarVisible = false
        tabCoordinator.setTopNavigationVisible(false)
    }

    func browserShowTopNav() {
        viewModel.topNavigationBarVisible = true
        preferencesStore.topNavigationBarVisible = true
        tabCoordinator.setTopNavigationVisible(true)
    }

    func browserUpdateTextFontSize() { updateTextFontSize() }
    func browserCaptureSnapshotForCurrentTab() { tabCoordinator.captureSnapshotForCurrentTab() }
    func browserRecreateActiveWebViewPreservingCurrentURL() { tabCoordinator.recreateActiveWebViewPreservingCurrentURL() }

    func browserBringCursorToFront() {
        view.bringSubviewToFront(remoteInputController.cursorView)
        view.bringSubviewToFront(statusOverlayView)
    }

    func browserToggleNavigationMode() {
        remoteInputController.toggleCursorMode()
    }

    func browserShowStatusToast(_ message: String) {
        statusOverlayView.showToast(message)
    }
}

// MARK: - BrowserVideoPlaybackCoordinatorHost

extension BrowserViewController: BrowserVideoPlaybackCoordinatorHost {
    var browserPresentedViewController: UIViewController? { presentedViewController }
    var browserCurrentPageTitle: String? { activeWebView?.title }

    func browserDOMCursorPoint() async -> CGPoint {
        guard let webView = activeWebView else { return .zero }
        return await domInteractionService.domPoint(
            forCursorOrigin: remoteInputController.cursorView.frame.origin,
            in: view,
            webView: webView
        )
    }
}

// MARK: - BrowserTabCoordinatorHost

extension BrowserViewController: BrowserTabCoordinatorHost {
    func browserTabCoordinatorPresentViewController(_ viewController: UIViewController) {
        browserPresentViewController(viewController)
    }
    func browserTabCoordinatorUpdateTextFontSize() { updateTextFontSize() }
    func browserTabCoordinatorIsCursorModeEnabled() -> Bool { remoteInputController.isCursorModeEnabled }
    func browserTabCoordinatorIsTabOverviewVisible() -> Bool { tabOverviewController.isVisible }
}

// MARK: - BrowserTabOverviewControllerHost

extension BrowserViewController: BrowserTabOverviewControllerHost {
    func browserTabOverviewControllerCursorModeEnabled() -> Bool { remoteInputController.isCursorModeEnabled }
    func browserTabOverviewControllerSetCursorModeEnabled(_ enabled: Bool) { remoteInputController.setCursorModeEnabled(enabled) }
    func browserTabOverviewControllerPresentViewController(_ viewController: UIViewController) { present(viewController, animated: true) }
    func browserTabOverviewControllerCreateNewTab(loadingHomePage: Bool) { tabCoordinator.createNewTab(loadingHomePage: loadingHomePage) }
    func browserTabOverviewControllerSwitchToTab(at index: Int) { tabCoordinator.switchToTab(at: index) }
    func browserTabOverviewControllerCloseTab(at index: Int) { tabCoordinator.closeTab(at: index) }
}

// MARK: - BrowserPageActionCoordinatorHost

extension BrowserViewController: BrowserPageActionCoordinatorHost {
    func browserPageActionCoordinatorPresentViewController(_ viewController: UIViewController) {
        browserPresentViewController(viewController)
    }
    func browserPageActionCoordinatorCreateNewTab(with request: URLRequest) -> Bool {
        tabCoordinator.createNewTab(with: request)
    }
}

// MARK: - BrowserRemoteInputControllerHost

extension BrowserViewController: BrowserRemoteInputControllerHost {
    var browserRemoteInputControllerActiveScrollView: UIScrollView? { activeWebView?.scrollView }
    var browserRemoteInputControllerPresentedViewController: UIViewController? { presentedViewController }
    var browserRemoteInputControllerTopBarFocusActive: Bool { isTopBarFocusActive }
    var browserRemoteInputControllerCanActivateTopBarFocus: Bool { canActivateTopBarFocusMode }
    var browserRemoteInputControllerTabOverviewVisible: Bool { tabOverviewController.isVisible }

    func browserRemoteInputControllerActivateTopBarFocus() { activateTopBarFocusMode() }
    func browserRemoteInputControllerDeactivateTopBarFocus() { deactivateTopBarFocusMode() }
    func browserRemoteInputControllerDismissTabOverview() { tabOverviewController.dismiss() }
    func browserRemoteInputControllerHandleTabOverviewAlternateAction() { tabOverviewController.handleAlternateAction() }

    func browserRemoteInputControllerHandlePrimaryAction(preferNavElement: Bool) {
        guard let webView = activeWebView else { return }
        let webPoint = view.convert(remoteInputController.cursorView.frame.origin, to: webView)
        if webPoint.y < 0 && !preferNavElement {
            activateTopBarFocusMode()
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let domPoint = await self.browserDOMCursorPoint()
            _ = await self.pageActionCoordinator.handlePageSelection(
                atDOMPoint: domPoint,
                preferNavElement: preferNavElement,
                webView: webView
            )
        }
    }

    func browserRemoteInputControllerHandleMenuPress() {
        if presentedViewController != nil {
            dismiss(animated: true)
        } else if activeWebView?.canGoBack == true {
            activeWebView?.goBack()
        } else {
            let alert = UIAlertController(title: "Exit App?", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Exit", style: .destructive) { _ in
                exit(EXIT_SUCCESS)
            })
            alert.addAction(UIAlertAction(title: "Dismiss", style: .cancel))
            present(alert, animated: true)
        }
    }

    func browserRemoteInputControllerHandlePlayPausePress() {
        if presentedViewController != nil {
            dismiss(animated: true)
        } else {
            requestQuickMenu()
        }
    }

    func browserRemoteInputControllerHandleAdvancedMenuPress() {
        deactivateTopBarFocusMode()
        menuCoordinator.showAdvancedMenu()
    }

    func browserRemoteInputControllerHoverState(atCursorPoint point: CGPoint) async -> Bool {
        guard let webView = activeWebView, webView.request != nil else { return false }
        let webPoint = view.convert(point, to: webView)
        guard webPoint.y >= 0 else { return false }
        let domPoint = await domInteractionService.domPoint(forCursorOrigin: point, in: view, webView: webView)
        return await pageActionCoordinator.hoverState(atDOMPoint: domPoint, webView: webView)
    }

    func browserRemoteInputControllerPushScroll(inDirection direction: CGPoint, amount: CGFloat) async -> Bool {
        guard let webView = activeWebView, webView.request != nil else { return false }
        let webPoint = view.convert(remoteInputController.cursorView.frame.origin, to: webView)
        guard webPoint.y >= 0 else { return false }
        let scale = await webView.webScale()
        let domPoint = CGPoint(x: webPoint.x / scale, y: webPoint.y / scale)
        return await domInteractionService.pushScroll(
            atDOMPoint: domPoint,
            direction: direction,
            amount: amount / scale,
            zone: 120.0 / scale,
            webView: webView
        )
    }

    func browserRemoteInputControllerNavigate(inDirection direction: CGPoint, allowScroll: Bool) async -> BrowserViewNavigationStepResult? {
        guard let webView = activeWebView, webView.request != nil else { return nil }
        let scale = await webView.webScale()
        var webPoint = view.convert(remoteInputController.cursorView.frame.origin, to: webView)
        webPoint.x = max(0, webPoint.x)
        webPoint.y = max(0, webPoint.y)
        let domPoint = CGPoint(x: webPoint.x / scale, y: webPoint.y / scale)

        guard let step = await domInteractionService.navigationTarget(
            fromDOMPoint: domPoint,
            direction: direction,
            allowScroll: allowScroll,
            webView: webView
        ) else {
            return nil
        }
        return convertNavigationStep(step, scale: scale, webView: webView)
    }

    func browserRemoteInputControllerFocusInitialElement(nearCursorPoint point: CGPoint) async -> BrowserViewNavigationStepResult? {
        guard let webView = activeWebView, webView.request != nil else { return nil }
        let scale = await webView.webScale()
        let webPoint = view.convert(point, to: webView)
        let domPoint = CGPoint(x: max(0, webPoint.x) / scale, y: max(0, webPoint.y) / scale)
        guard let step = await domInteractionService.focusInitialElement(nearDOMPoint: domPoint, webView: webView) else {
            return nil
        }
        return convertNavigationStep(step, scale: scale, webView: webView)
    }

    func browserRemoteInputControllerRefreshCurrentFocusedElement() async -> BrowserViewNavigationStepResult? {
        guard let webView = activeWebView, webView.request != nil else { return nil }
        let scale = await webView.webScale()
        guard let step = await domInteractionService.currentFocusedElementRect(in: webView) else {
            return nil
        }
        return convertNavigationStep(step, scale: scale, webView: webView)
    }

    func browserRemoteInputControllerClearNavigationFocus() async {
        guard let webView = activeWebView else { return }
        await domInteractionService.clearNavigationFocus(in: webView)
    }

    private func convertNavigationStep(_ step: BrowserNavigationStepResult, scale: CGFloat, webView: BrowserWebView) -> BrowserViewNavigationStepResult {
        let targetWebPoint = CGPoint(x: step.domPoint.x * scale, y: step.domPoint.y * scale)
        let viewPoint = view.convert(targetWebPoint, from: webView)
        let webRect = CGRect(
            x: step.domRect.origin.x * scale,
            y: step.domRect.origin.y * scale,
            width: step.domRect.width * scale,
            height: step.domRect.height * scale
        )
        let viewRect = view.convert(webRect, from: webView)
        let preview = !step.href.isEmpty ? step.href : step.label
        return BrowserViewNavigationStepResult(
            found: step.found,
            scrolled: step.scrolled,
            atTopEdge: step.atTopEdge,
            viewPoint: viewPoint,
            viewRect: viewRect,
            previewText: preview
        )
    }

    func browserRemoteInputControllerSetWebInteractionEnabled(_ enabled: Bool) {
        activeWebView?.isUserInteractionEnabled = enabled
    }

    func browserRemoteInputControllerPersistSession() {
        tabCoordinator.persistSession()
    }

    func browserRemoteInputControllerDidSwitchMode(cursorModeEnabled: Bool) {
        statusOverlayView.showToast(cursorModeEnabled ? "Cursor Mode" : "D-Pad Navigation")
    }

    func browserRemoteInputControllerUpdateLinkPreview(_ text: String?) {
        statusOverlayView.updateLinkPreview(text)
    }
}

// MARK: - BrowserWebViewDelegate

extension BrowserViewController: BrowserWebViewDelegate {
    func webView(_ webView: BrowserWebView, shouldCreateNewTabWith request: URLRequest?, navigationType: Int) -> Bool {
        guard let request else { return false }
        return tabCoordinator.createNewTab(with: request)
    }

    func webView(_ webView: BrowserWebView, shouldStartLoadWith request: URLRequest?, navigationType: Int) -> Bool {
        tabCoordinator.prepareTab(for: request, webView: webView)
        return true
    }

    func webViewDidStartLoad(_ webView: BrowserWebView) {
        remoteInputController.hideNavigationHighlight()
        tabCoordinator.webViewDidStartLoad(webView)
    }

    func webView(_ webView: BrowserWebView, didUpdateProgress progress: Double) {
        tabCoordinator.webViewDidUpdateProgress(progress, webView: webView)
    }

    func webView(_ webView: BrowserWebView, didBlockPopupOrRedirect message: String) {
        statusOverlayView.showToast(message)
    }

    func webViewDidFinishLoad(_ webView: BrowserWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.tabCoordinator.webViewDidFinishLoad(webView)
            if self.tabOverviewController.isVisible {
                if let tab = self.tabCoordinator.tab(for: webView),
                   let index = self.viewModel.tabs.firstIndex(where: { $0 === tab }) {
                    self.tabOverviewController.updateCard(at: index)
                } else {
                    self.tabOverviewController.reload()
                }
            } else if webView === self.activeWebView && !self.remoteInputController.isCursorModeEnabled {
                self.remoteInputController.focusInitialNavigationTarget()
            }
        }
    }

    func webView(_ webView: BrowserWebView, didFailLoadWithError error: Error) {
        guard let tab = tabCoordinator.tab(for: webView) else { return }
        let nsError = error as NSError
        if let failingURL = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           let currentURL = webView.request?.url?.absoluteString,
           !currentURL.isEmpty,
           failingURL.absoluteString != currentURL {
            return
        }

        if tab === tabCoordinator.activeTab {
            topMenuView.loadingSpinner.stopAnimating()
            topMenuView.setLoadingProgress(0.0)
        } else {
            return
        }

        if navigationService.shouldIgnoreLoadError(error) {
            return
        }

        let alert = UIAlertController(
            title: "Could Not Load Webpage",
            message: error.localizedDescription,
            preferredStyle: .alert
        )
        if tab.requestURL.count > 1 {
            alert.addAction(UIAlertAction(title: "Google This Page", style: .default) { [weak self] _ in
                if let req = self?.navigationService.googleSearchRequest(forFailedURLString: tab.requestURL) {
                    self?.activeWebView?.loadRequest(req)
                }
            })
        }
        if let urlStr = activeWebView?.request?.url?.absoluteString, !urlStr.isEmpty {
            alert.addAction(UIAlertAction(title: "Reload Page", style: .default) { [weak self] _ in
                self?.tabCoordinator.previousURL = ""
                self?.activeWebView?.reload()
            })
        } else {
            alert.addAction(UIAlertAction(title: "Enter a URL or Search", style: .default) { [weak self] _ in
                self?.showInputURLorSearchGoogle()
            })
        }
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }
}
