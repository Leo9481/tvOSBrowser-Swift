import os
import UIKit

@MainActor
protocol BrowserMenuCoordinatorHost: AnyObject {
    var browserWebView: BrowserWebView? { get }
    var browserPreviousURL: String { get set }
    var browserTextFontSize: Int { get set }
    var browserTopMenuShowing: Bool { get }
    var browserFullscreenVideoPlaybackEnabled: Bool { get set }
    var browserIsCursorModeEnabled: Bool { get }

    func browserPresentViewController(_ viewController: UIViewController)
    func browserLoadHomePage()
    func browserShowHints()
    func browserShowTabOverview()
    func browserCreateNewTab(loadingHomePage: Bool)
    func browserHideTopNav()
    func browserShowTopNav()
    func browserUpdateTextFontSize()
    func browserCaptureSnapshotForCurrentTab()
    func browserRecreateActiveWebViewPreservingCurrentURL()
    func browserBringCursorToFront()
    func browserToggleNavigationMode()
    func browserShowStatusToast(_ message: String)
}

private struct BrowserAdvancedMenuItem {
    let title: String
    let style: UIAlertAction.Style
    let handler: @MainActor () -> Void
}

private struct BrowserAdvancedMenuSection {
    let title: String
    let items: [BrowserAdvancedMenuItem]
}

@MainActor
private final class BrowserAdvancedMenuViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private static let cellIdentifier = "BrowserAdvancedMenuCell"
    private static let titleLabelTag = 9191
    private static let focusBackgroundTag = 9292

    private let menuTitle: String
    private let sections: [BrowserAdvancedMenuSection]
    private let footerText: String

    private let dimView = UIView()
    private var panelView: UIVisualEffectView!
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var panelTrailingConstraint: NSLayoutConstraint!
    private var panelWidth: CGFloat = 560
    private var didAnimateIn = false
    private var dismissalInProgress = false
    private var usingNativeGlassEffect = false

    init(title: String, sections: [BrowserAdvancedMenuSection], footerText: String) {
        self.menuTitle = title
        self.sections = sections
        self.footerText = footerText
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overCurrentContext
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makePanelEffect() -> UIVisualEffect {
        #if compiler(>=6.2)
        if #available(tvOS 26.0, *) {
            usingNativeGlassEffect = true
            return UIGlassEffect(style: .regular)
        }
        #endif
        usingNativeGlassEffect = false
        return UIBlurEffect(style: .dark)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let effect = makePanelEffect()
        panelWidth = min(max(view.bounds.width * 0.36, 500.0), 700.0)

        dimView.translatesAutoresizingMaskIntoConstraints = false
        dimView.backgroundColor = usingNativeGlassEffect ? .clear : UIColor(white: 0.0, alpha: 0.45)
        dimView.alpha = 0.0
        view.addSubview(dimView)

        panelView = UIVisualEffectView(effect: effect)
        panelView.translatesAutoresizingMaskIntoConstraints = false
        panelView.backgroundColor = .clear
        panelView.layer.cornerRadius = 28.0
        panelView.layer.masksToBounds = true
        panelView.layer.borderWidth = usingNativeGlassEffect ? 0.0 : 1.0
        panelView.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        view.addSubview(panelView)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = menuTitle
        titleLabel.font = .boldSystemFont(ofSize: 34.0)
        titleLabel.textColor = .label
        panelView.contentView.addSubview(titleLabel)

        let separator = UIView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = .separator
        panelView.contentView.addSubview(separator)

        let footerLabel = UILabel()
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.text = footerText
        footerLabel.textAlignment = .center
        footerLabel.font = .systemFont(ofSize: 20.0, weight: .regular)
        footerLabel.textColor = .secondaryLabel
        panelView.contentView.addSubview(footerLabel)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 68.0
        tableView.backgroundColor = .clear
        tableView.preservesSuperviewLayoutMargins = false
        tableView.layoutMargins = .zero
        tableView.directionalLayoutMargins = .zero
        tableView.insetsLayoutMarginsFromSafeArea = false
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.clipsToBounds = false
        tableView.remembersLastFocusedIndexPath = true
        tableView.contentInset = .zero
        tableView.showsVerticalScrollIndicator = false
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.insetsContentViewsToSafeArea = false
        panelView.contentView.addSubview(tableView)

        panelTrailingConstraint = panelView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: panelWidth + 32.0)

        NSLayoutConstraint.activate([
            dimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimView.topAnchor.constraint(equalTo: view.topAnchor),
            dimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            panelView.widthAnchor.constraint(equalToConstant: panelWidth),
            panelView.topAnchor.constraint(equalTo: view.topAnchor, constant: 16.0),
            panelView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16.0),
            panelTrailingConstraint,

            titleLabel.leadingAnchor.constraint(equalTo: panelView.leadingAnchor, constant: 32.0),
            titleLabel.trailingAnchor.constraint(equalTo: panelView.trailingAnchor, constant: -32.0),
            titleLabel.topAnchor.constraint(equalTo: panelView.topAnchor, constant: 26.0),

            separator.leadingAnchor.constraint(equalTo: panelView.leadingAnchor, constant: 20.0),
            separator.trailingAnchor.constraint(equalTo: panelView.trailingAnchor, constant: -20.0),
            separator.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 20.0),
            separator.heightAnchor.constraint(equalToConstant: 1.0),

            tableView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 12.0),
            tableView.leadingAnchor.constraint(equalTo: panelView.leadingAnchor, constant: 16.0),
            tableView.trailingAnchor.constraint(equalTo: panelView.trailingAnchor, constant: -16.0),
            tableView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8.0),

            footerLabel.leadingAnchor.constraint(equalTo: panelView.leadingAnchor, constant: 24.0),
            footerLabel.trailingAnchor.constraint(equalTo: panelView.trailingAnchor, constant: -24.0),
            footerLabel.bottomAnchor.constraint(equalTo: panelView.bottomAnchor, constant: -12.0),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAnimateIn else { return }
        didAnimateIn = true
        panelTrailingConstraint.constant = -16.0
        UIView.animate(withDuration: 0.28, delay: 0, options: .curveEaseOut) {
            self.dimView.alpha = 1.0
            self.view.layoutIfNeeded()
        }
    }

    func dismissMenu(completion: (() -> Void)? = nil) {
        guard !dismissalInProgress else { return }
        dismissalInProgress = true
        panelTrailingConstraint.constant = panelWidth + 32.0
        UIView.animate(withDuration: 0.22, delay: 0, options: .curveEaseIn, animations: {
            self.dimView.alpha = 0.0
            self.view.layoutIfNeeded()
        }, completion: { _ in
            self.dismiss(animated: false, completion: completion)
        })
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections.indices.contains(section) ? sections[section].items.count : 0
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections.indices.contains(section) ? sections[section].title : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell: UITableViewCell
        if let dequeued = tableView.dequeueReusableCell(withIdentifier: Self.cellIdentifier) {
            cell = dequeued
        } else {
            cell = UITableViewCell(style: .default, reuseIdentifier: Self.cellIdentifier)
            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.clipsToBounds = false
            cell.contentView.clipsToBounds = false
            cell.preservesSuperviewLayoutMargins = false
            cell.layoutMargins = .zero
            cell.selectionStyle = .none
            cell.focusStyle = .custom

            let focusBg = UIView()
            focusBg.translatesAutoresizingMaskIntoConstraints = false
            focusBg.tag = Self.focusBackgroundTag
            focusBg.backgroundColor = UIColor(white: 1.0, alpha: 0.18)
            focusBg.layer.cornerRadius = 12.0
            focusBg.alpha = 0.0
            cell.contentView.addSubview(focusBg)

            let titleLabel = UILabel()
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.tag = Self.titleLabelTag
            titleLabel.font = .systemFont(ofSize: 31.0, weight: .regular)
            titleLabel.numberOfLines = 1
            cell.contentView.addSubview(titleLabel)

            NSLayoutConstraint.activate([
                focusBg.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                focusBg.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
                focusBg.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 2),
                focusBg.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -2),

                titleLabel.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 24),
                titleLabel.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -24),
                titleLabel.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        }

        let item = sections[indexPath.section].items[indexPath.row]
        if let titleLabel = cell.contentView.viewWithTag(Self.titleLabelTag) as? UILabel {
            titleLabel.text = item.title
            titleLabel.textColor = item.style == .destructive ? .systemRed : .label
        }
        cell.contentView.viewWithTag(Self.focusBackgroundTag)?.alpha = cell.isFocused ? 1.0 : 0.0
        return cell
    }

    func tableView(
        _ tableView: UITableView,
        didUpdateFocusIn context: UITableViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        let prevCell = context.previouslyFocusedIndexPath.flatMap { tableView.cellForRow(at: $0) }
        let nextCell = context.nextFocusedIndexPath.flatMap { tableView.cellForRow(at: $0) }
        coordinator.addCoordinatedAnimations({
            prevCell?.contentView.viewWithTag(Self.focusBackgroundTag)?.alpha = 0.0
            nextCell?.contentView.viewWithTag(Self.focusBackgroundTag)?.alpha = 1.0
        }, completion: nil)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let handler = sections[indexPath.section].items[indexPath.row].handler
        dismissMenu {
            handler()
        }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [tableView]
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.first?.type == .menu {
            dismissMenu()
            return
        }
        super.pressesEnded(presses, with: event)
    }
}

@MainActor
final class BrowserMenuCoordinator {
    private static let logger = Logger(subsystem: "com.tvosbrowser.swift", category: "MenuCoordinator")

    private weak var host: BrowserMenuCoordinatorHost?
    private let preferencesStore: BrowserPreferencesStore

    init(host: BrowserMenuCoordinatorHost, preferencesStore: BrowserPreferencesStore? = nil) {
        self.host = host
        self.preferencesStore = preferencesStore ?? BrowserPreferencesStore()
        self.preferencesStore.ensureUserAgentConsistency()
    }

    func showAdvancedMenu() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let footer = version.isEmpty ? "" : "Version \(version)"
        let menuVC = BrowserAdvancedMenuViewController(
            title: "tvOS Browser",
            sections: makeSections(),
            footerText: footer
        )
        host?.browserPresentViewController(menuVC)
    }

    private func makeSections() -> [BrowserAdvancedMenuSection] {
        guard let host else { return [] }

        let navModeTitle = host.browserIsCursorModeEnabled ? "Switch to D-Pad Navigation" : "Switch to Cursor Mode"
        let topBarTitle = host.browserTopMenuShowing ? "Hide Top Navigation Bar" : "Show Top Navigation Bar"
        let scalesFit = host.browserWebView?.scalesPageToFit ?? preferencesStore.scalePagesToFit
        let scalingTitle = scalesFit ? "Stop Scaling Pages to Fit" : "Scale Pages to Fit"
        let fullscreenEnabled = host.browserFullscreenVideoPlaybackEnabled
        let fullscreenTitle = fullscreenEnabled ? "Disable Full Screen Player" : "Enable Full Screen Player"
        let mobileMode = preferencesStore.mobileModeEnabled
        let uaTitle = mobileMode ? "Switch to Desktop User Agent" : "Switch to Mobile User Agent"

        return [
            BrowserAdvancedMenuSection(title: "Navigation", items: [
                BrowserAdvancedMenuItem(title: "Go To Home Page", style: .default) { [weak host] in
                    host?.browserLoadHomePage()
                },
                BrowserAdvancedMenuItem(title: "Set Current Page As Home Page", style: .default) { [weak self] in
                    guard let self, let urlStr = self.host?.browserWebView?.request?.url?.absoluteString, !urlStr.isEmpty else { return }
                    self.preferencesStore.homePageURLString = urlStr
                    self.host?.browserShowStatusToast("Home Page Updated")
                },
                BrowserAdvancedMenuItem(title: "Favorites", style: .default) { [weak self] in
                    self?.presentFavoritesMenu()
                },
                BrowserAdvancedMenuItem(title: "History", style: .default) { [weak self] in
                    self?.presentHistoryMenu()
                },
                BrowserAdvancedMenuItem(title: "Show Tabs", style: .default) { [weak host] in
                    host?.browserShowTabOverview()
                },
                BrowserAdvancedMenuItem(title: "Open New Tab", style: .default) { [weak host] in
                    host?.browserCreateNewTab(loadingHomePage: true)
                },
                BrowserAdvancedMenuItem(title: navModeTitle, style: .default) { [weak host] in
                    host?.browserToggleNavigationMode()
                },
            ]),
            BrowserAdvancedMenuSection(title: "Appearance", items: [
                BrowserAdvancedMenuItem(title: topBarTitle, style: .default) { [weak self] in
                    self?.toggleTopNavigationBar()
                },
                BrowserAdvancedMenuItem(title: scalingTitle, style: .default) { [weak self] in
                    self?.setPageScalingEnabled(!scalesFit)
                },
                BrowserAdvancedMenuItem(title: "Increase Font Size (\(host.browserTextFontSize)%)", style: .default) { [weak host] in
                    guard let host else { return }
                    host.browserTextFontSize += 10
                    host.browserUpdateTextFontSize()
                    host.browserShowStatusToast("Font Size: \(host.browserTextFontSize)%")
                },
                BrowserAdvancedMenuItem(title: "Decrease Font Size", style: .default) { [weak host] in
                    guard let host else { return }
                    host.browserTextFontSize -= 10
                    host.browserUpdateTextFontSize()
                    host.browserShowStatusToast("Font Size: \(host.browserTextFontSize)%")
                },
                BrowserAdvancedMenuItem(title: "Reset Font Size", style: .default) { [weak host] in
                    guard let host else { return }
                    host.browserTextFontSize = BrowserViewModel.defaultTextFontSize
                    host.browserUpdateTextFontSize()
                    host.browserShowStatusToast("Font Size Reset (100%)")
                },
            ]),
            BrowserAdvancedMenuSection(title: "Video Playback", items: [
                BrowserAdvancedMenuItem(title: fullscreenTitle, style: .default) { [weak host] in
                    guard let host else { return }
                    host.browserFullscreenVideoPlaybackEnabled = !fullscreenEnabled
                    host.browserShowStatusToast(!fullscreenEnabled ? "Full Screen Player Enabled" : "Full Screen Player Disabled")
                },
            ]),
            BrowserAdvancedMenuSection(title: "Compatibility", items: [
                BrowserAdvancedMenuItem(title: uaTitle, style: .default) { [weak self] in
                    let nextUA = mobileMode ? BrowserPreferencesStore.desktopUserAgent : BrowserPreferencesStore.mobileUserAgent
                    self?.applyUserAgent(nextUA, mobileMode: !mobileMode)
                },
            ]),
            makeContentBlockingSection(),
            BrowserAdvancedMenuSection(title: "Diagnostics", items: [
                BrowserAdvancedMenuItem(title: "Content Blocking Diagnostics", style: .default) { [weak self] in
                    self?.presentContentBlockingDiagnostics()
                },
                BrowserAdvancedMenuItem(title: "Media Diagnostics", style: .default) { [weak self] in
                    Task { @MainActor in
                        await self?.presentMediaDiagnostics()
                    }
                },
                BrowserAdvancedMenuItem(title: "Inspect WebKit Media Prefs", style: .default) { [weak self] in
                    self?.presentWebKitRuntimeMediaPreferences()
                },
            ]),
            BrowserAdvancedMenuSection(title: "Maintenance", items: [
                BrowserAdvancedMenuItem(title: "Clear Cache", style: .destructive) { [weak self] in
                    Task { @MainActor in
                        await self?.clearCacheAndReload()
                    }
                },
                BrowserAdvancedMenuItem(title: "Clear Cookies", style: .destructive) { [weak self] in
                    Task { @MainActor in
                        await self?.clearCookiesAndReload()
                    }
                },
            ]),
            BrowserAdvancedMenuSection(title: "Help", items: [
                BrowserAdvancedMenuItem(title: "Usage Guide", style: .default) { [weak host] in
                    host?.browserShowHints()
                },
            ]),
        ]
    }

    private func makeContentBlockingSection() -> BrowserAdvancedMenuSection {
        let blocker = ContentBlocker.shared
        let settings = blocker.settings

        var items: [BrowserAdvancedMenuItem] = [
            BrowserAdvancedMenuItem(
                title: "Block Ads: \(settings.ads ? "On" : "Off")",
                style: .default
            ) { [weak self] in
                let updated = ContentBlocker.shared.settings.with(.ads, on: !settings.ads)
                ContentBlocker.shared.update(updated)
                self?.host?.browserShowStatusToast("Block Ads: \(updated.ads ? "On" : "Off")")
            },
            BrowserAdvancedMenuItem(
                title: "Block Trackers: \(settings.trackers ? "On" : "Off")",
                style: .default
            ) { [weak self] in
                let updated = ContentBlocker.shared.settings.with(.trackers, on: !settings.trackers)
                ContentBlocker.shared.update(updated)
                self?.host?.browserShowStatusToast("Block Trackers: \(updated.trackers ? "On" : "Off")")
            },
            BrowserAdvancedMenuItem(
                title: "Hide Cookie Banners: \(settings.cookieBanners ? "On" : "Off")",
                style: .default
            ) { [weak self] in
                let updated = ContentBlocker.shared.settings.with(.cookieBanners, on: !settings.cookieBanners)
                ContentBlocker.shared.update(updated)
                self?.host?.browserShowStatusToast("Hide Cookie Banners: \(updated.cookieBanners ? "On" : "Off")")
            },
        ]

        if let hostName = host?.browserWebView?.request?.url?.host, !hostName.isEmpty {
            let siteKey = blockingSiteKey(hostName)
            let isAllOff = settings.allOff(for: hostName)
            let title = isAllOff ? "Turn On Blocking on \(siteKey)" : "Turn Off Blocking on \(siteKey)"
            items.append(BrowserAdvancedMenuItem(title: title, style: .default) { [weak self] in
                let targetOn = isAllOff
                var updated = ContentBlocker.shared.settings
                for category in BlockCategory.allCases {
                    updated = updated.withSite(category, host: hostName, on: targetOn)
                }
                ContentBlocker.shared.update(updated)
                self?.host?.browserShowStatusToast(targetOn ? "Blocking On for \(siteKey)" : "Blocking Off for \(siteKey)")
            })
        }

        items.append(BrowserAdvancedMenuItem(title: "Update Filter Lists Now", style: .default) { [weak self] in
            self?.host?.browserShowStatusToast("Updating Filter Lists…")
            Task { @MainActor [weak self] in
                let lastModified = await ContentBlocker.shared.forceUpdateLists()
                if let lastModified, let displayDate = FilterListUpdates.displayDate(lastModified) {
                    self?.host?.browserShowStatusToast("Filter Lists Updated (\(displayDate))")
                } else {
                    self?.host?.browserShowStatusToast("Filter Lists Up to Date")
                }
            }
        })

        return BrowserAdvancedMenuSection(title: "Content Blocking", items: items)
    }

    // MARK: - Actions

    private func toggleTopNavigationBar() {
        guard let host else { return }
        if host.browserTopMenuShowing {
            let alert = UIAlertController(
                title: "Hide Top Navigation Bar?",
                message: "You can still open the side menu by double-pressing the Play/Pause button.",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Hide Bar", style: .destructive) { [weak host] _ in
                host?.browserHideTopNav()
            })
            host.browserPresentViewController(alert)
        } else {
            host.browserShowTopNav()
        }
    }

    private func loadStoredURLString(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return }
        var request = URLRequest(url: url)
        let ua = preferencesStore.userAgent
        if !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        host?.browserWebView?.loadRequest(request)
    }

    private func presentFavoritesMenu() {
        let favorites = preferencesStore.favorites
        let alert = UIAlertController(title: "Favorites", message: nil, preferredStyle: .alert)

        for entry in favorites {
            let urlString = entry.first ?? ""
            let title = entry.count > 1 ? entry[1] : ""
            let display = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? urlString : title
            guard !display.isEmpty else { continue }
            alert.addAction(UIAlertAction(title: display, style: .default) { [weak self] _ in
                self?.loadStoredURLString(urlString)
            })
        }

        if !favorites.isEmpty {
            alert.addAction(UIAlertAction(title: "Delete a Favorite", style: .destructive) { [weak self] _ in
                self?.presentDeleteFavoriteMenu()
            })
        }

        alert.addAction(UIAlertAction(title: "Add Current Page to Favorites", style: .default) { [weak self] _ in
            self?.presentAddFavoritePrompt()
        })
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func presentDeleteFavoriteMenu() {
        let favorites = preferencesStore.favorites
        let alert = UIAlertController(title: "Delete a Favorite", message: "Select a favorite to delete", preferredStyle: .alert)

        for (index, entry) in favorites.enumerated() {
            let urlString = entry.first ?? ""
            let title = entry.count > 1 ? entry[1] : ""
            let display = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? urlString : title
            guard !urlString.isEmpty else { continue }
            alert.addAction(UIAlertAction(title: display, style: .default) { [weak self] _ in
                guard let self else { return }
                var updated = favorites
                if updated.indices.contains(index) {
                    updated.remove(at: index)
                    self.preferencesStore.favorites = updated
                }
            })
        }

        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func presentAddFavoritePrompt() {
        let pageTitle = host?.browserWebView?.title ?? ""
        let currentURL = host?.browserWebView?.request?.url?.absoluteString ?? ""
        let alert = UIAlertController(title: "Name New Favorite", message: currentURL, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "Name New Favorite"
            textField.text = pageTitle
            textField.textColor = .label
            textField.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: "Save", style: .destructive) { [weak self, weak alert] _ in
            guard let self else { return }
            let entered = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let savedTitle = entered.isEmpty ? currentURL : entered
            var updated = self.preferencesStore.favorites
            updated.append([currentURL, savedTitle])
            self.preferencesStore.favorites = updated
            self.host?.browserShowStatusToast("Saved to Favorites")
        })
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func presentHistoryMenu() {
        let history = preferencesStore.history
        let alert = UIAlertController(title: "History", message: nil, preferredStyle: .alert)

        if !history.isEmpty {
            alert.addAction(UIAlertAction(title: "Clear History", style: .destructive) { [weak self] _ in
                self?.preferencesStore.history = []
                self?.host?.browserShowStatusToast("History Cleared")
            })
        }

        for entry in history {
            let urlString = entry.first ?? ""
            let title = entry.count > 1 ? entry[1] : ""
            let display: String
            if !title.isEmpty && !urlString.isEmpty {
                display = "\(title) - \(urlString)"
            } else {
                display = title.isEmpty ? urlString : title
            }
            guard !display.isEmpty else { continue }
            alert.addAction(UIAlertAction(title: display, style: .default) { [weak self] _ in
                self?.loadStoredURLString(urlString)
            })
        }

        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func applyUserAgent(_ userAgent: String, mobileMode: Bool) {
        preferencesStore.userAgent = userAgent
        preferencesStore.mobileModeEnabled = mobileMode
        if let urlStr = host?.browserWebView?.request?.url?.absoluteString, !urlStr.isEmpty {
            host?.browserCaptureSnapshotForCurrentTab()
        }
        Task { @MainActor [weak self] in
            await BrowserWebView.resetWebsiteData()
            self?.host?.browserRecreateActiveWebViewPreservingCurrentURL()
            self?.host?.browserBringCursorToFront()
            self?.host?.browserShowStatusToast(mobileMode ? "Switched to Mobile UA" : "Switched to Desktop UA")
        }
    }

    private func setPageScalingEnabled(_ enabled: Bool) {
        preferencesStore.scalePagesToFit = enabled
        host?.browserWebView?.scalesPageToFit = enabled
        host?.browserWebView?.contentMode = enabled ? .scaleAspectFit : .scaleToFill
        host?.browserWebView?.reload()
    }

    private func clearCacheAndReload() async {
        await BrowserWebView.clearCachedData()
        host?.browserPreviousURL = ""
        host?.browserWebView?.reload()
        host?.browserShowStatusToast("Cache Cleared")
    }

    private func clearCookiesAndReload() async {
        await BrowserWebView.clearCookies()
        host?.browserPreviousURL = ""
        host?.browserWebView?.reload()
        host?.browserShowStatusToast("Cookies Cleared")
    }

    private func presentMediaDiagnostics() async {
        let script = """
        (function(){
            function canPlay(t){ try { var v=document.createElement('video'); return v && v.canPlayType ? String(v.canPlayType(t)||'') : 'n/a'; } catch(e){ return 'error'; } }
            function mse(t){ try { return (typeof MediaSource!=='undefined' && MediaSource.isTypeSupported) ? (MediaSource.isTypeSupported(t)?'yes':'no') : 'n/a'; } catch(e){ return 'error'; } }
            var video=document.querySelector('video');
            return JSON.stringify({
                href: String((window.location && window.location.href) || ''),
                userAgent: String((navigator && navigator.userAgent) || ''),
                mediaSource: typeof MediaSource !== 'undefined' ? 'yes' : 'no',
                managedMediaSource: typeof ManagedMediaSource !== 'undefined' ? 'yes' : 'no',
                videoElement: video ? 'yes' : 'no',
                videoSrc: video ? String(video.currentSrc || video.src || '') : '',
                hls: canPlay('application/vnd.apple.mpegurl'),
                mp4H264: canPlay('video/mp4; codecs="avc1.42E01E, mp4a.40.2"'),
                mp4Hevc: canPlay('video/mp4; codecs="hvc1.1.6.L93.B0, mp4a.40.2"'),
                webmVp9: canPlay('video/webm; codecs="vp9"'),
                mseMp4H264: mse('video/mp4; codecs="avc1.42E01E, mp4a.40.2"'),
                mseWebmVp9: mse('video/webm; codecs="vp9"')
            });
        })()
        """

        guard let raw = await host?.browserWebView?.evaluateJavaScript(script),
              let data = raw.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let alert = UIAlertController(title: "Media Diagnostics", message: "The page did not return diagnostics data.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: nil, style: .cancel))
            host?.browserPresentViewController(alert)
            return
        }

        let str: (String) -> String = { key in
            (dict[key] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "n/a"
        }

        let message = """
        Mode: \(preferencesStore.mobileModeEnabled ? "Mobile" : "Desktop")
        URL: \(str("href"))
        MediaSource: \(str("mediaSource")) | ManagedMSE: \(str("managedMediaSource"))
        Video Element: \(str("videoElement"))
        Video Src: \(str("videoSrc"))
        canPlay HLS: \(str("hls")) | H.264: \(str("mp4H264")) | HEVC: \(str("mp4Hevc")) | VP9: \(str("webmVp9"))
        MSE H.264: \(str("mseMp4H264")) | VP9: \(str("mseWebmVp9"))
        """
        Self.logger.info("MediaDiagnostics:\n\(message)")
        let alert = UIAlertController(title: "Media Diagnostics", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func presentWebKitRuntimeMediaPreferences() {
        let report = host?.browserWebView?.runtimeMediaPreferenceReport() ?? "Unavailable"
        Self.logger.info("WebKitMediaPrefs:\n\(report)")
        let preview = report.count > 1800
            ? String(report.prefix(1800)) + "\n\nFull report logged to console."
            : report
        let alert = UIAlertController(title: "WebKit Media Prefs", message: preview, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }

    private func presentContentBlockingDiagnostics() {
        let report = BrowserWebView.contentBlockingCapabilityReport()
        Self.logger.info("ContentBlockingCapabilities:\n\(report)")
        let alert = UIAlertController(title: "Content Blocking Diagnostics", message: report, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPresentViewController(alert)
    }
}
