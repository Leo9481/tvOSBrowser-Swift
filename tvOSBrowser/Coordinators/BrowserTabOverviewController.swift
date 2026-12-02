import UIKit

@MainActor
protocol BrowserTabOverviewControllerHost: AnyObject {
    func browserTabOverviewControllerCursorModeEnabled() -> Bool
    func browserTabOverviewControllerSetCursorModeEnabled(_ enabled: Bool)
    func browserTabOverviewControllerPresentViewController(_ viewController: UIViewController)
    func browserTabOverviewControllerCreateNewTab(loadingHomePage: Bool)
    func browserTabOverviewControllerSwitchToTab(at index: Int)
    func browserTabOverviewControllerCloseTab(at index: Int)
}

private final class BrowserTopAlignedLabel: UILabel {
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        var rect = super.textRect(forBounds: bounds, limitedToNumberOfLines: numberOfLines)
        rect.origin.y = bounds.origin.y
        return rect
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: textRect(forBounds: rect, limitedToNumberOfLines: numberOfLines))
    }
}

private final class BrowserTabOverviewCell: UICollectionViewCell {
    static let reuseIdentifier = "TabCard"
    static let cardWidth: CGFloat = 584.0
    static let cardHeight: CGFloat = 535.0
    private static let thumbnailHeight: CGFloat = 347.0

    private let cardBackgroundView = UIView()
    private let thumbnailView = UIImageView()
    private let addIconBackdropView = UIView()
    private let addIconView = UIImageView(image: UIImage(named: "plus"))
    private let titleLabel = UILabel()
    private let urlLabel = BrowserTopAlignedLabel()
    private let hintLabel = UILabel()
    private var isAddCard = false
    private var isActiveTab = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        clipsToBounds = false
        contentView.clipsToBounds = false

        cardBackgroundView.frame = contentView.bounds
        cardBackgroundView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cardBackgroundView.backgroundColor = UIColor(white: 0.14, alpha: 1.0)
        cardBackgroundView.layer.cornerRadius = 30.0
        cardBackgroundView.clipsToBounds = true
        contentView.addSubview(cardBackgroundView)

        thumbnailView.frame = CGRect(x: 0, y: 0, width: Self.cardWidth, height: Self.thumbnailHeight)
        thumbnailView.backgroundColor = UIColor(white: 0.18, alpha: 1.0)
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        cardBackgroundView.addSubview(thumbnailView)

        addIconBackdropView.frame = CGRect(x: (Self.cardWidth - 144) / 2, y: (Self.cardHeight - 144) / 2, width: 144, height: 144)
        addIconBackdropView.isHidden = true
        cardBackgroundView.addSubview(addIconBackdropView)

        addIconView.frame = CGRect(x: 12, y: 12, width: 120, height: 120)
        addIconView.contentMode = .scaleAspectFit
        addIconBackdropView.addSubview(addIconView)

        titleLabel.frame = CGRect(x: 30, y: 369, width: Self.cardWidth - 60, height: 36)
        titleLabel.textColor = .white
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        cardBackgroundView.addSubview(titleLabel)

        urlLabel.frame = CGRect(x: 30, y: 409, width: Self.cardWidth - 60, height: 64)
        urlLabel.textColor = UIColor(white: 1.0, alpha: 0.55)
        urlLabel.font = .preferredFont(forTextStyle: .body)
        urlLabel.lineBreakMode = .byTruncatingMiddle
        urlLabel.numberOfLines = 2
        cardBackgroundView.addSubview(urlLabel)

        hintLabel.frame = CGRect(x: 30, y: Self.cardHeight - 44, width: Self.cardWidth - 60, height: 24)
        hintLabel.textColor = UIColor(white: 1.0, alpha: 0.58)
        hintLabel.font = .preferredFont(forTextStyle: .caption1)
        hintLabel.textAlignment = .right
        hintLabel.isHidden = true
        cardBackgroundView.addSubview(hintLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        transform = .identity
    }

    func configureAsAddCard() {
        isAddCard = true
        isActiveTab = false
        thumbnailView.isHidden = true
        thumbnailView.image = nil
        addIconBackdropView.isHidden = false
        titleLabel.text = "New Tab"
        urlLabel.text = "Open the home page"
        hintLabel.isHidden = true
        updateAppearance()
    }

    func configure(with tab: BrowserTabViewModel, isActive: Bool) {
        isAddCard = false
        isActiveTab = isActive
        thumbnailView.isHidden = false
        thumbnailView.image = tab.snapshotImage
        addIconBackdropView.isHidden = true
        titleLabel.text = tab.title.isEmpty ? "New Tab" : tab.title
        urlLabel.text = tab.urlString.isEmpty ? "Home page" : tab.urlString
        hintLabel.text = "Play/Pause to Close"
        hintLabel.isHidden = !isFocused
        updateAppearance()
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({
            self.updateAppearance()
        }, completion: nil)
    }

    private func updateAppearance() {
        let focused = isFocused
        cardBackgroundView.backgroundColor = isAddCard
            ? UIColor(white: focused ? 0.20 : 0.16, alpha: 1.0)
            : UIColor(white: isActiveTab ? 0.18 : 0.14, alpha: 1.0)
        layer.shadowColor = UIColor(red: 0.23, green: 0.57, blue: 1.0, alpha: 1.0).cgColor
        layer.shadowOffset = .zero
        layer.shadowOpacity = (focused || isActiveTab) ? 0.78 : 0.0
        layer.shadowRadius = focused ? 18.0 : 12.0
        transform = focused ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        hintLabel.isHidden = isAddCard || !focused
    }
}

@MainActor
private final class BrowserTabOverviewViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private weak var overviewController: BrowserTabOverviewController?
    private let dimView = UIView()
    private let panelView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private var collectionView: UICollectionView!
    private var preferredFocusItemIndex: Int?

    init(overviewController: BrowserTabOverviewController) {
        self.overviewController = overviewController
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overCurrentContext
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        dimView.translatesAutoresizingMaskIntoConstraints = false
        dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.45)
        view.addSubview(dimView)

        panelView.translatesAutoresizingMaskIntoConstraints = false
        panelView.alpha = 0.98
        panelView.layer.cornerRadius = 43.0
        panelView.layer.masksToBounds = true
        view.addSubview(panelView)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "Tabs"
        titleLabel.textColor = .white
        titleLabel.font = .preferredFont(forTextStyle: .title1)
        panelView.contentView.addSubview(titleLabel)

        let subtitleLabel = UILabel()
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.text = "Switch tabs, open a new one, or close the focused tab."
        subtitleLabel.textColor = UIColor(white: 1.0, alpha: 0.6)
        subtitleLabel.font = .preferredFont(forTextStyle: .body)
        panelView.contentView.addSubview(subtitleLabel)

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 50.4
        layout.minimumInteritemSpacing = 50.4
        layout.sectionInset = UIEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        layout.itemSize = CGSize(width: BrowserTabOverviewCell.cardWidth, height: BrowserTabOverviewCell.cardHeight)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.remembersLastFocusedIndexPath = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(BrowserTabOverviewCell.self, forCellWithReuseIdentifier: BrowserTabOverviewCell.reuseIdentifier)
        panelView.contentView.addSubview(collectionView)

        let footerLabel = UILabel()
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.text = "Select: Open   Play/Pause: Close Focused Tab   Menu: Dismiss"
        footerLabel.textColor = UIColor(white: 1.0, alpha: 0.62)
        footerLabel.font = .preferredFont(forTextStyle: .caption1)
        footerLabel.textAlignment = .center
        panelView.contentView.addSubview(footerLabel)

        let panelWidth = max(860.0, min(view.bounds.width - 80.0, 1760.0))
        let panelHeight = max(760.0, view.bounds.height - 208.0)

        NSLayoutConstraint.activate([
            dimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimView.topAnchor.constraint(equalTo: view.topAnchor),
            dimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            panelView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panelView.topAnchor.constraint(equalTo: view.topAnchor, constant: 120),
            panelView.widthAnchor.constraint(equalToConstant: panelWidth),
            panelView.heightAnchor.constraint(equalToConstant: panelHeight),

            titleLabel.leadingAnchor.constraint(equalTo: panelView.contentView.leadingAnchor, constant: 54),
            titleLabel.topAnchor.constraint(equalTo: panelView.contentView.topAnchor, constant: 34),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: panelView.contentView.trailingAnchor, constant: -54),
            titleLabel.heightAnchor.constraint(equalToConstant: 64),

            subtitleLabel.leadingAnchor.constraint(equalTo: panelView.contentView.leadingAnchor, constant: 54),
            subtitleLabel.topAnchor.constraint(equalTo: panelView.contentView.topAnchor, constant: 94),
            subtitleLabel.trailingAnchor.constraint(equalTo: panelView.contentView.trailingAnchor, constant: -54),
            subtitleLabel.heightAnchor.constraint(equalToConstant: 36),

            collectionView.leadingAnchor.constraint(equalTo: panelView.contentView.leadingAnchor, constant: 54),
            collectionView.trailingAnchor.constraint(equalTo: panelView.contentView.trailingAnchor, constant: -54),
            collectionView.topAnchor.constraint(equalTo: panelView.contentView.topAnchor, constant: 166),
            collectionView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -18),

            footerLabel.leadingAnchor.constraint(equalTo: panelView.contentView.leadingAnchor, constant: 54),
            footerLabel.trailingAnchor.constraint(equalTo: panelView.contentView.trailingAnchor, constant: -54),
            footerLabel.bottomAnchor.constraint(equalTo: panelView.contentView.bottomAnchor, constant: -24),
            footerLabel.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        overviewController?.overviewViewControllerDidDisappear(self)
    }

    func reload() {
        let count = overviewController?.numberOfDisplayItems ?? 0
        if preferredFocusItemIndex == nil {
            preferredFocusItemIndex = currentFocusedItemIndex() ?? overviewController?.activeTabDisplayItemIndex
        }
        if count > 0, let idx = preferredFocusItemIndex {
            preferredFocusItemIndex = min(max(idx, 0), count - 1)
        }
        collectionView.reloadData()
        DispatchQueue.main.async {
            self.setNeedsFocusUpdate()
            self.updateFocusIfNeeded()
        }
    }

    func updateCard(atTabIndex index: Int) {
        guard let overviewController, overviewController.viewModel.tabs.indices.contains(index) else {
            reload()
            return
        }
        let indexPath = IndexPath(item: index, section: 0)
        if collectionView.indexPathsForVisibleItems.contains(indexPath) {
            collectionView.reloadItems(at: [indexPath])
        } else {
            collectionView.reloadData()
        }
    }

    func handleAlternateAction() {
        guard let focused = currentFocusedItemIndex(),
              let overviewController,
              overviewController.viewModel.tabs.indices.contains(focused) else {
            return
        }
        preferredFocusItemIndex = focused
        overviewController.handleCloseRequest(forDisplayItemIndex: focused)
    }

    private func currentFocusedItemIndex() -> Int? {
        for indexPath in collectionView.indexPathsForVisibleItems {
            if let cell = collectionView.cellForItem(at: indexPath), cell.isFocused {
                return indexPath.item
            }
        }
        return nil
    }

    // MARK: - UICollectionViewDataSource / Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? (overviewController?.numberOfDisplayItems ?? 0) : 0
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: BrowserTabOverviewCell.reuseIdentifier,
            for: indexPath
        ) as! BrowserTabOverviewCell

        guard let overviewController else { return cell }
        if indexPath.item == overviewController.viewModel.tabs.count {
            cell.configureAsAddCard()
        } else if let tab = overviewController.tab(forDisplayItemIndex: indexPath.item) {
            cell.configure(with: tab, isActive: indexPath.item == overviewController.activeTabDisplayItemIndex)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        overviewController?.handleSelection(forDisplayItemIndex: indexPath.item)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        let count = overviewController?.numberOfDisplayItems ?? 0
        guard count > 0 else { return nil }
        let preferred = preferredFocusItemIndex ?? overviewController?.activeTabDisplayItemIndex ?? 0
        return IndexPath(item: min(max(preferred, 0), count - 1), section: 0)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [collectionView]
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let press = presses.first {
            if press.type == .menu {
                overviewController?.dismiss()
                return
            }
            if press.type == .playPause {
                handleAlternateAction()
                return
            }
        }
        super.pressesEnded(presses, with: event)
    }
}

@MainActor
final class BrowserTabOverviewController {
    private weak var host: BrowserTabOverviewControllerHost?
    let viewModel: BrowserViewModel
    private(set) var isVisible = false
    private var cursorModeBeforeShowing = false
    private weak var presentedVC: BrowserTabOverviewViewController?

    init(host: BrowserTabOverviewControllerHost, viewModel: BrowserViewModel) {
        self.host = host
        self.viewModel = viewModel
    }

    var numberOfDisplayItems: Int {
        viewModel.tabs.count + 1
    }

    var activeTabDisplayItemIndex: Int {
        viewModel.activeTabIndex ?? 0
    }

    func tab(forDisplayItemIndex index: Int) -> BrowserTabViewModel? {
        viewModel.tabs.indices.contains(index) ? viewModel.tabs[index] : nil
    }

    func show() {
        if isVisible {
            reload()
            return
        }
        cursorModeBeforeShowing = host?.browserTabOverviewControllerCursorModeEnabled() ?? false
        isVisible = true
        host?.browserTabOverviewControllerSetCursorModeEnabled(false)

        let vc = BrowserTabOverviewViewController(overviewController: self)
        presentedVC = vc
        host?.browserTabOverviewControllerPresentViewController(vc)
    }

    func dismiss() {
        guard isVisible else { return }
        guard let vc = presentedVC else {
            overviewViewControllerDidDisappear(nil)
            return
        }
        vc.dismiss(animated: true)
    }

    func reload() {
        presentedVC?.reload()
    }

    func updateCard(at index: Int) {
        presentedVC?.updateCard(atTabIndex: index)
    }

    func handleAlternateAction() {
        presentedVC?.handleAlternateAction()
    }

    func handleSelection(forDisplayItemIndex index: Int) {
        if index >= viewModel.tabs.count {
            if let vc = presentedVC {
                vc.dismiss(animated: true) { [weak self] in
                    self?.host?.browserTabOverviewControllerCreateNewTab(loadingHomePage: true)
                }
            } else {
                host?.browserTabOverviewControllerCreateNewTab(loadingHomePage: true)
            }
            return
        }
        host?.browserTabOverviewControllerSwitchToTab(at: index)
        dismiss()
    }

    func handleCloseRequest(forDisplayItemIndex index: Int) {
        guard viewModel.tabs.indices.contains(index), viewModel.tabs.count > 1 else { return }
        host?.browserTabOverviewControllerCloseTab(at: index)
        reload()
    }

    fileprivate func overviewViewControllerDidDisappear(_ vc: UIViewController?) {
        if let vc, vc !== presentedVC { return }
        presentedVC = nil
        guard isVisible else { return }
        isVisible = false
        host?.browserTabOverviewControllerSetCursorModeEnabled(cursorModeBeforeShowing)
    }
}
