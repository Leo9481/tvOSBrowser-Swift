import UIKit

enum BrowserTopBarAction: Int {
    case back = 0
    case refresh
    case forward
    case home
    case tabs
    case url
    case fullscreen
    case menu
}

@MainActor
protocol BrowserTopBarViewDelegate: AnyObject {
    func browserTopBarView(_ topBarView: BrowserTopBarView, didTrigger action: BrowserTopBarAction)
}

private final class BrowserTopBarFocusButton: UIButton {
    let topBarAction: BrowserTopBarAction

    init(action: BrowserTopBarAction, accessibilityLabel: String) {
        self.topBarAction = action
        super.init(frame: .zero)
        backgroundColor = .clear
        isHidden = true
        isEnabled = false
        self.accessibilityLabel = accessibilityLabel
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFocused: Bool {
        isEnabled && !isHidden && alpha > 0.01
    }

    override func soundIdentifierForFocusUpdate(in context: UIFocusUpdateContext) -> UIFocusSoundIdentifier? {
        .default
    }
}

@MainActor
final class BrowserTopBarView: UIVisualEffectView {
    static let barHeight: CGFloat = 94.0

    private static let horizontalInset: CGFloat = 40.0
    private static let verticalInset: CGFloat = 8.0
    private static let chromeHeight: CGFloat = 86.0
    private static let maxWidth: CGFloat = 1760.0
    private static let iconSize: CGFloat = 52.0
    private static let leadingPadding: CGFloat = 28.0
    private static let trailingPadding: CGFloat = 26.0
    private static let iconSpacing: CGFloat = 24.0
    private static let labelSpacing: CGFloat = 28.0
    private static let spinnerSpacing: CGFloat = 22.0
    private static let focusHighlightInset: CGFloat = 10.0
    private static let uniformFocusHeight: CGFloat = 72.0

    weak var delegate: BrowserTopBarViewDelegate?

    let urlLabel = UILabel()
    let loadingSpinner = UIActivityIndicatorView(style: .medium)

    private let chromeContainerView = UIView()
    private let chromeEffectView = UIVisualEffectView(effect: nil)
    private let focusGlowView = UIView()
    private let progressTrackView = UIView()
    private let progressBarView = UIView()
    private let tabCountBadgeLabel = UILabel()

    private let backImageView: UIImageView
    private let refreshImageView: UIImageView
    private let forwardImageView: UIImageView
    private let homeImageView: UIImageView
    private let tabsImageView: UIImageView
    private let fullscreenImageView: UIImageView
    private let menuImageView: UIImageView

    private let backFocusButton: BrowserTopBarFocusButton
    private let refreshFocusButton: BrowserTopBarFocusButton
    private let forwardFocusButton: BrowserTopBarFocusButton
    private let homeFocusButton: BrowserTopBarFocusButton
    private let tabsFocusButton: BrowserTopBarFocusButton
    private let urlFocusButton: BrowserTopBarFocusButton
    private let fullscreenFocusButton: BrowserTopBarFocusButton
    private let menuFocusButton: BrowserTopBarFocusButton
    private let focusButtons: [BrowserTopBarFocusButton]

    private weak var lastFocusedButton: BrowserTopBarFocusButton?
    private var currentProgress: Double = 0.0

    private(set) var isFocusModeActive: Bool = false

    override init(effect: UIVisualEffect? = nil) {
        backImageView = Self.makeIconView(named: "go-back-left-arrow")
        refreshImageView = Self.makeIconView(named: "refresh-button")
        forwardImageView = Self.makeIconView(named: "right-arrow-forward")
        homeImageView = Self.makeIconView(named: "house-outline")
        tabsImageView = Self.makeIconView(named: "multi-tab")
        fullscreenImageView = Self.makeIconView(named: "resize-arrows")
        menuImageView = Self.makeIconView(named: "menu-2")

        backFocusButton = BrowserTopBarFocusButton(action: .back, accessibilityLabel: "Back")
        refreshFocusButton = BrowserTopBarFocusButton(action: .refresh, accessibilityLabel: "Reload")
        forwardFocusButton = BrowserTopBarFocusButton(action: .forward, accessibilityLabel: "Forward")
        homeFocusButton = BrowserTopBarFocusButton(action: .home, accessibilityLabel: "Home")
        tabsFocusButton = BrowserTopBarFocusButton(action: .tabs, accessibilityLabel: "Tabs")
        urlFocusButton = BrowserTopBarFocusButton(action: .url, accessibilityLabel: "Enter URL or Search")
        fullscreenFocusButton = BrowserTopBarFocusButton(action: .fullscreen, accessibilityLabel: "Top Navigation Visibility")
        menuFocusButton = BrowserTopBarFocusButton(action: .menu, accessibilityLabel: "Menu")

        focusButtons = [
            backFocusButton,
            refreshFocusButton,
            forwardFocusButton,
            homeFocusButton,
            tabsFocusButton,
            urlFocusButton,
            fullscreenFocusButton,
            menuFocusButton,
        ]

        super.init(effect: nil)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeIconView(named name: String) -> UIImageView {
        let imageView = UIImageView(image: UIImage(named: name))
        imageView.isUserInteractionEnabled = false
        imageView.contentMode = .scaleAspectFit
        imageView.alpha = 0.95
        return imageView
    }

    private func setupViews() {
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = true
        contentView.clipsToBounds = false

        chromeContainerView.backgroundColor = .clear
        chromeContainerView.isUserInteractionEnabled = true
        chromeContainerView.clipsToBounds = false
        contentView.addSubview(chromeContainerView)

        chromeEffectView.isUserInteractionEnabled = true
        chromeEffectView.clipsToBounds = true
        chromeContainerView.addSubview(chromeEffectView)

        focusGlowView.backgroundColor = .clear
        focusGlowView.isUserInteractionEnabled = false
        focusGlowView.isHidden = true
        focusGlowView.layer.shadowColor = UIColor(red: 0.23, green: 0.57, blue: 1.0, alpha: 1.0).cgColor
        focusGlowView.layer.shadowOffset = .zero
        focusGlowView.layer.shadowOpacity = 0.0
        focusGlowView.layer.shadowRadius = 18.0
        chromeContainerView.insertSubview(focusGlowView, belowSubview: chromeEffectView)

        urlLabel.text = "tvOS Browser"
        urlLabel.textAlignment = .center
        urlLabel.textColor = UIColor(white: 1.0, alpha: 0.78)
        urlLabel.font = .preferredFont(forTextStyle: .headline)
        urlLabel.lineBreakMode = .byTruncatingTail
        chromeEffectView.contentView.addSubview(urlLabel)

        loadingSpinner.color = UIColor(white: 1.0, alpha: 0.92)
        loadingSpinner.hidesWhenStopped = true
        chromeEffectView.contentView.addSubview(loadingSpinner)

        for iconView in [backImageView, refreshImageView, forwardImageView, homeImageView, tabsImageView, fullscreenImageView, menuImageView] {
            chromeEffectView.contentView.addSubview(iconView)
        }

        tabCountBadgeLabel.font = .systemFont(ofSize: 16, weight: .bold)
        tabCountBadgeLabel.textColor = .white
        tabCountBadgeLabel.backgroundColor = UIColor(red: 0.20, green: 0.52, blue: 1.0, alpha: 0.92)
        tabCountBadgeLabel.textAlignment = .center
        tabCountBadgeLabel.layer.cornerRadius = 11
        tabCountBadgeLabel.clipsToBounds = true
        tabCountBadgeLabel.isUserInteractionEnabled = false
        tabCountBadgeLabel.text = "1"
        chromeEffectView.contentView.addSubview(tabCountBadgeLabel)

        progressTrackView.backgroundColor = .clear
        progressTrackView.isUserInteractionEnabled = false
        chromeEffectView.contentView.addSubview(progressTrackView)

        progressBarView.backgroundColor = UIColor(red: 0.30, green: 0.64, blue: 1.0, alpha: 0.95)
        progressBarView.layer.cornerRadius = 2.0
        progressBarView.alpha = 0.0
        progressTrackView.addSubview(progressBarView)

        for button in focusButtons {
            button.addTarget(self, action: #selector(handleFocusButtonPrimaryAction(_:)), for: .primaryActionTriggered)
            chromeEffectView.contentView.addSubview(button)
        }

        applyVisualStyle()
    }

    private func applyVisualStyle() {
        #if compiler(>=6.2)
        if #available(tvOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .regular)
            glassEffect.isInteractive = true
            glassEffect.tintColor = UIColor(white: 1.0, alpha: 0.10)
            chromeEffectView.effect = glassEffect
            chromeEffectView.alpha = 1.0
            chromeContainerView.layer.shadowOpacity = 0.0
            chromeContainerView.layer.borderWidth = 0.0
            return
        }
        #endif

        chromeEffectView.effect = UIBlurEffect(style: .dark)
        chromeEffectView.alpha = 0.98
        chromeContainerView.layer.shadowColor = UIColor.black.cgColor
        chromeContainerView.layer.shadowOpacity = 0.28
        chromeContainerView.layer.shadowOffset = CGSize(width: 0, height: 12)
        chromeContainerView.layer.shadowRadius = 22
        chromeContainerView.layer.borderColor = UIColor(white: 1.0, alpha: 0.14).cgColor
        chromeContainerView.layer.borderWidth = 1.0
    }

    func updateNavigationAvailability(canGoBack: Bool, canGoForward: Bool, tabCount: Int) {
        backImageView.alpha = canGoBack ? 0.95 : 0.32
        forwardImageView.alpha = canGoForward ? 0.95 : 0.32
        tabCountBadgeLabel.text = "\(max(1, tabCount))"
        tabCountBadgeLabel.isHidden = tabCount <= 1
    }

    func setLoadingProgress(_ progress: Double) {
        let clamped = min(max(progress, 0.0), 1.0)
        currentProgress = clamped
        let isComplete = clamped >= 0.995 || clamped <= 0.0
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.updateProgressBarFrame()
            self.progressBarView.alpha = isComplete ? 0.0 : 1.0
        }
    }

    private func updateProgressBarFrame() {
        let trackWidth = progressTrackView.bounds.width
        let barWidth = trackWidth * CGFloat(currentProgress)
        progressBarView.frame = CGRect(x: 0, y: 0, width: barWidth, height: progressTrackView.bounds.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.frame = bounds

        let width = max(860.0, min(bounds.width - Self.horizontalInset * 2.0, Self.maxWidth))
        let originX = floor((bounds.width - width) / 2.0)
        let chromeFrame = CGRect(x: originX, y: Self.verticalInset, width: width, height: Self.chromeHeight)

        chromeContainerView.frame = chromeFrame
        chromeContainerView.layer.cornerRadius = chromeFrame.height / 2.0
        chromeContainerView.layer.shadowPath = UIBezierPath(
            roundedRect: chromeContainerView.bounds,
            cornerRadius: chromeContainerView.layer.cornerRadius
        ).cgPath

        chromeEffectView.frame = chromeContainerView.bounds
        chromeEffectView.layer.cornerRadius = chromeContainerView.layer.cornerRadius

        let iconY = floor((chromeFrame.height - Self.iconSize) / 2.0)
        var leftX = Self.leadingPadding
        for iconView in [backImageView, refreshImageView, forwardImageView, homeImageView, tabsImageView] {
            iconView.frame = CGRect(x: leftX, y: iconY, width: Self.iconSize, height: Self.iconSize)
            leftX += Self.iconSize + Self.iconSpacing
        }

        tabCountBadgeLabel.frame = CGRect(
            x: tabsImageView.frame.maxX - 16,
            y: tabsImageView.frame.minY - 4,
            width: 22,
            height: 22
        )

        var rightX = chromeFrame.width - Self.trailingPadding - Self.iconSize
        menuImageView.frame = CGRect(x: rightX, y: iconY, width: Self.iconSize, height: Self.iconSize)

        rightX = menuImageView.frame.minX - Self.iconSpacing - Self.iconSize
        fullscreenImageView.frame = CGRect(x: rightX, y: iconY, width: Self.iconSize, height: Self.iconSize)

        let spinnerSide: CGFloat = 34.0
        rightX = fullscreenImageView.frame.minX - Self.spinnerSpacing - spinnerSide
        loadingSpinner.frame = CGRect(
            x: rightX,
            y: floor((chromeFrame.height - spinnerSide) / 2.0),
            width: spinnerSide,
            height: spinnerSide
        )

        let labelOriginX = tabsImageView.frame.maxX + Self.labelSpacing
        let labelTrailingX = loadingSpinner.frame.minX - Self.labelSpacing
        let labelWidth = max(200.0, labelTrailingX - labelOriginX)
        urlLabel.frame = CGRect(x: labelOriginX, y: 0, width: labelWidth, height: chromeFrame.height)

        progressTrackView.frame = CGRect(x: 42, y: chromeFrame.height - 4, width: chromeFrame.width - 84, height: 3.5)
        updateProgressBarFrame()

        backFocusButton.frame = focusFrame(forIcon: backImageView)
        refreshFocusButton.frame = focusFrame(forIcon: refreshImageView)
        forwardFocusButton.frame = focusFrame(forIcon: forwardImageView)
        homeFocusButton.frame = focusFrame(forIcon: homeImageView)
        tabsFocusButton.frame = focusFrame(forIcon: tabsImageView)
        urlFocusButton.frame = focusFrame(forLabel: urlLabel)
        fullscreenFocusButton.frame = focusFrame(forIcon: fullscreenImageView)
        menuFocusButton.frame = focusFrame(forIcon: menuImageView)

        if !isFocusModeActive {
            resetFocusVisualState()
        } else {
            updateHighlightFrameForCurrentFocus()
        }
    }

    func setFocusModeActive(_ active: Bool) {
        guard isFocusModeActive != active else { return }
        isFocusModeActive = active
        for button in focusButtons {
            button.isHidden = !active
            button.isEnabled = active
        }
        if !active {
            lastFocusedButton = nil
            resetFocusVisualState()
        } else {
            setNeedsLayout()
        }
    }

    var preferredFocusItem: UIView? {
        guard isFocusModeActive else { return nil }
        return lastFocusedButton ?? urlFocusButton
    }

    @objc private func handleFocusButtonPrimaryAction(_ button: BrowserTopBarFocusButton) {
        delegate?.browserTopBarView(self, didTrigger: button.topBarAction)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)

        let nextButton = context.nextFocusedView as? BrowserTopBarFocusButton
        if let nextButton {
            lastFocusedButton = nextButton
        }

        coordinator.addCoordinatedAnimations({
            guard self.isFocusModeActive, let nextButton else {
                self.focusGlowView.alpha = 0.0
                self.focusGlowView.layer.shadowOpacity = 0.0
                return
            }
            self.applyFocusGlow(for: nextButton)
        }, completion: {
            if !self.isFocusModeActive || nextButton == nil {
                self.resetFocusVisualState()
            }
        })
    }

    private func uniformFocusFrame(for rect: CGRect, horizontalInset: CGFloat) -> CGRect {
        let normalizedHeight = min(Self.uniformFocusHeight, chromeEffectView.bounds.height)
        let originY = floor((chromeEffectView.bounds.height - normalizedHeight) / 2.0)
        var frame = rect
        frame.origin.x -= horizontalInset
        frame.size.width += horizontalInset * 2.0
        frame.origin.y = originY
        frame.size.height = normalizedHeight
        return frame.integral
    }

    private func focusFrame(forIcon view: UIView) -> CGRect {
        uniformFocusFrame(for: view.frame, horizontalInset: 12.0)
    }

    private func focusFrame(forLabel view: UIView) -> CGRect {
        uniformFocusFrame(for: view.frame, horizontalInset: 16.0)
    }

    private func glowFrame(for button: BrowserTopBarFocusButton) -> CGRect {
        button.frame.insetBy(dx: Self.focusHighlightInset, dy: 0).integral.insetBy(dx: -4, dy: -4)
    }

    private func ensureFocusGlowAttached() {
        if focusGlowView.superview !== chromeContainerView {
            focusGlowView.removeFromSuperview()
            chromeContainerView.insertSubview(focusGlowView, belowSubview: chromeEffectView)
        }
    }

    private func applyFocusGlow(for button: BrowserTopBarFocusButton) {
        ensureFocusGlowAttached()
        let frame = glowFrame(for: button)
        focusGlowView.isHidden = false
        focusGlowView.alpha = 1.0
        focusGlowView.frame = frame
        focusGlowView.layer.cornerRadius = min(frame.height / 2.0, 24.0)
        focusGlowView.layer.shadowPath = UIBezierPath(
            roundedRect: focusGlowView.bounds,
            cornerRadius: focusGlowView.layer.cornerRadius
        ).cgPath
        focusGlowView.layer.shadowRadius = 18.0
        focusGlowView.layer.shadowOpacity = 0.78
    }

    private func updateHighlightFrameForCurrentFocus() {
        guard isFocusModeActive, let button = lastFocusedButton, button.isFocused else { return }
        applyFocusGlow(for: button)
    }

    private func resetFocusVisualState() {
        focusGlowView.layer.removeAllAnimations()
        focusGlowView.isHidden = true
        focusGlowView.alpha = 0.0
        focusGlowView.frame = .zero
        focusGlowView.layer.shadowOpacity = 0.0
        focusGlowView.layer.shadowPath = nil
        focusGlowView.removeFromSuperview()
    }
}
