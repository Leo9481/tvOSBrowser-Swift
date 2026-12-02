import QuartzCore
import UIKit

struct BrowserViewNavigationStepResult {
    let found: Bool
    let scrolled: Bool
    let atTopEdge: Bool
    let viewPoint: CGPoint
    let viewRect: CGRect
    let previewText: String
}

@MainActor
protocol BrowserRemoteInputControllerHost: AnyObject {
    var browserRemoteInputControllerActiveScrollView: UIScrollView? { get }
    var browserRemoteInputControllerPresentedViewController: UIViewController? { get }
    var browserRemoteInputControllerTopBarFocusActive: Bool { get }
    var browserRemoteInputControllerCanActivateTopBarFocus: Bool { get }
    var browserRemoteInputControllerTabOverviewVisible: Bool { get }

    func browserRemoteInputControllerActivateTopBarFocus()
    func browserRemoteInputControllerDeactivateTopBarFocus()
    func browserRemoteInputControllerDismissTabOverview()
    func browserRemoteInputControllerHandleTabOverviewAlternateAction()
    func browserRemoteInputControllerHandlePrimaryAction(preferNavElement: Bool)
    func browserRemoteInputControllerHandleMenuPress()
    func browserRemoteInputControllerHandlePlayPausePress()
    func browserRemoteInputControllerHandleAdvancedMenuPress()
    func browserRemoteInputControllerHoverState(atCursorPoint point: CGPoint) async -> Bool
    func browserRemoteInputControllerPushScroll(inDirection direction: CGPoint, amount: CGFloat) async -> Bool
    func browserRemoteInputControllerNavigate(inDirection direction: CGPoint, allowScroll: Bool) async -> BrowserViewNavigationStepResult?
    func browserRemoteInputControllerFocusInitialElement(nearCursorPoint point: CGPoint) async -> BrowserViewNavigationStepResult?
    func browserRemoteInputControllerRefreshCurrentFocusedElement() async -> BrowserViewNavigationStepResult?
    func browserRemoteInputControllerClearNavigationFocus() async
    func browserRemoteInputControllerSetWebInteractionEnabled(_ enabled: Bool)
    func browserRemoteInputControllerPersistSession()
    func browserRemoteInputControllerDidSwitchMode(cursorModeEnabled: Bool)
    func browserRemoteInputControllerUpdateLinkPreview(_ text: String?)
}

@MainActor
final class BrowserRemoteInputController {
    private static let defaultCursorImage = UIImage(named: "Cursor")
    private static let pointerCursorImage = UIImage(named: "Pointer")

    private static let dpadTapStep: CGFloat = 48.0
    private static let dpadMinSpeed: CGFloat = 380.0
    private static let dpadMaxSpeed: CGFloat = 1900.0
    private static let dpadHoldDelay: CFTimeInterval = 0.24
    private static let dpadRampDuration: CFTimeInterval = 1.1
    private static let dpadEdgeMargin: CGFloat = 6.0
    private static let playPauseHoldDuration: CFTimeInterval = 0.55
    private static let playPauseDoublePressWindow: CFTimeInterval = 0.55
    private static let navRepeatStartInterval: CFTimeInterval = 0.17
    private static let navRepeatMinInterval: CFTimeInterval = 0.085
    private static let navRepeatRampDuration: CFTimeInterval = 1.2
    private static let pushProbeInterval: CFTimeInterval = 0.05
    private static let pushScrollInterval: CFTimeInterval = 0.033
    private static let hoverThrottleInterval: CFTimeInterval = 0.06

    private weak var host: BrowserRemoteInputControllerHost?
    private weak var rootView: UIView?

    let cursorView: UIImageView
    let highlightView: UIView
    let manualScrollPanRecognizer: UIPanGestureRecognizer

    private(set) var isCursorModeEnabled: Bool = false {
        didSet {
            guard oldValue != isCursorModeEnabled else { return }
            lastTouchLocation = CGPoint(x: -1, y: -1)
            stopManualScrollInertia()
            stopDPadMovement()
            hideNavigationHighlight()
            refreshInteractionState()
            if !oldValue && isCursorModeEnabled {
                host?.browserRemoteInputControllerPersistSession()
                Task { @MainActor [weak self] in
                    await self?.host?.browserRemoteInputControllerClearNavigationFocus()
                }
            } else if oldValue && !isCursorModeEnabled {
                focusInitialNavigationTarget()
            }
            host?.browserRemoteInputControllerDidSwitchMode(cursorModeEnabled: isCursorModeEnabled)
        }
    }

    private var lastTouchLocation = CGPoint(x: -1, y: -1)
    private var manualScrollDisplayLink: CADisplayLink?
    private var manualScrollVelocity: CGPoint = .zero
    private var manualScrollLastTimestamp: CFTimeInterval = 0
    private var manualScrollLastMovementTimestamp: CFTimeInterval = 0

    private var lastDirectSelectPressTimestamp: CFTimeInterval = 0
    private var lastPlayPauseTimestamp: CFTimeInterval = 0
    private var playPauseHoldWorkItem: DispatchWorkItem?
    private var playPauseHoldFired = false

    private var dpadDisplayLink: CADisplayLink?
    private var dpadHeldType: UIPress.PressType?
    private var dpadPressHeld = false
    private var dpadNavStepInProgress = false
    private var dpadPushInProgress = false
    private var dpadHoldStart: CFTimeInterval = 0
    private var dpadLastTimestamp: CFTimeInterval = 0
    private var dpadLastNavTime: CFTimeInterval = 0
    private var dpadLastPushTime: CFTimeInterval = 0
    private var dpadPendingScroll: CGFloat = 0
    private var dpadScrolling = false
    private var dpadDidScroll = false
    private var dpadPressBeganAtTopEdge = false

    private var lastHoverCheckTime: CFTimeInterval = 0
    private var hoverCheckInProgress = false
    private var pendingHoverPoint: CGPoint?

    init(host: BrowserRemoteInputControllerHost, rootView: UIView) {
        self.host = host
        self.rootView = rootView

        cursorView = UIImageView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        cursorView.center = CGPoint(x: rootView.bounds.midX, y: rootView.bounds.midY)
        cursorView.image = Self.defaultCursorImage

        highlightView = UIView(frame: .zero)
        highlightView.isUserInteractionEnabled = false
        highlightView.isHidden = true
        highlightView.backgroundColor = UIColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 0.14)
        highlightView.layer.cornerRadius = 12.0
        highlightView.layer.borderWidth = 4.0
        highlightView.layer.borderColor = UIColor.white.cgColor
        highlightView.layer.shadowColor = UIColor(red: 0.22, green: 0.58, blue: 1.0, alpha: 1.0).cgColor
        highlightView.layer.shadowOpacity = 0.85
        highlightView.layer.shadowRadius = 14.0
        highlightView.layer.shadowOffset = .zero

        manualScrollPanRecognizer = UIPanGestureRecognizer()
        manualScrollPanRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        manualScrollPanRecognizer.cancelsTouchesInView = false
        manualScrollPanRecognizer.isEnabled = false
        manualScrollPanRecognizer.addTarget(self, action: #selector(handleManualScrollPan(_:)))
        rootView.addGestureRecognizer(manualScrollPanRecognizer)
    }

    func setCursorModeEnabled(_ enabled: Bool) {
        isCursorModeEnabled = enabled
    }

    func toggleCursorMode() {
        isCursorModeEnabled.toggle()
    }

    func refreshInteractionState() {
        guard let host else { return }
        let topBarActive = host.browserRemoteInputControllerTopBarFocusActive
        let tabOverviewVisible = host.browserRemoteInputControllerTabOverviewVisible
        let allowWeb = !isCursorModeEnabled && !tabOverviewVisible && !topBarActive

        host.browserRemoteInputControllerActiveScrollView?.isScrollEnabled = allowWeb
        manualScrollPanRecognizer.isEnabled = allowWeb
        host.browserRemoteInputControllerSetWebInteractionEnabled(allowWeb)

        cursorView.isHidden = !isCursorModeEnabled || tabOverviewVisible || topBarActive
        if isCursorModeEnabled || tabOverviewVisible || topBarActive {
            highlightView.isHidden = true
            host.browserRemoteInputControllerUpdateLinkPreview(nil)
        }
    }

    /// Automatically highlights the nearest focusable element when entering D-pad mode or finishing page load.
    func focusInitialNavigationTarget() {
        guard dpadNavigationControlActive else { return }
        let cursorOrigin = cursorView.frame.origin
        Task { @MainActor [weak self] in
            guard let self, self.dpadNavigationControlActive else { return }
            if let result = await self.host?.browserRemoteInputControllerFocusInitialElement(nearCursorPoint: cursorOrigin),
               result.found {
                self.setCursorOriginClamped(result.viewPoint, updateHover: false)
                self.showNavigationHighlight(for: result.viewRect, previewText: result.previewText)
            }
        }
    }

    /// Re-syncs the highlight ring after a manual scroll or dynamic page layout change.
    func syncNavigationHighlightWithDOM() {
        guard dpadNavigationControlActive, !highlightView.isHidden else { return }
        Task { @MainActor [weak self] in
            guard let self, self.dpadNavigationControlActive else { return }
            if let result = await self.host?.browserRemoteInputControllerRefreshCurrentFocusedElement(),
               result.found {
                self.setCursorOriginClamped(result.viewPoint, updateHover: false)
                self.showNavigationHighlight(for: result.viewRect, previewText: result.previewText)
            } else {
                self.hideNavigationHighlight()
            }
        }
    }

    func hideNavigationHighlight() {
        highlightView.isHidden = true
        host?.browserRemoteInputControllerUpdateLinkPreview(nil)
    }

    // MARK: - Highlight Ring Rendering

    private func showNavigationHighlight(for rect: CGRect, previewText: String) {
        guard !rect.isNull, !rect.isEmpty else {
            hideNavigationHighlight()
            return
        }
        let target = rect.insetBy(dx: -6, dy: -6)
        let adaptiveRadius = min(14.0, max(6.0, min(target.width, target.height) * 0.25))
        highlightView.layer.cornerRadius = adaptiveRadius

        if highlightView.isHidden {
            highlightView.frame = target
            highlightView.alpha = 0.0
            highlightView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            highlightView.isHidden = false
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                usingSpringWithDamping: 0.82,
                initialSpringVelocity: 0.6,
                options: [.beginFromCurrentState]
            ) {
                self.highlightView.alpha = 1.0
                self.highlightView.transform = .identity
            }
        } else {
            UIView.animate(
                withDuration: 0.16,
                delay: 0,
                usingSpringWithDamping: 0.84,
                initialSpringVelocity: 0.7,
                options: [.beginFromCurrentState]
            ) {
                self.highlightView.frame = target
                self.highlightView.alpha = 1.0
                self.highlightView.transform = .identity
            }
        }

        host?.browserRemoteInputControllerUpdateLinkPreview(previewText.isEmpty ? nil : previewText)
    }

    private func pulseHighlightForSelection() {
        guard !highlightView.isHidden else { return }
        UIView.animate(withDuration: 0.07, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: {
            self.highlightView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
            self.highlightView.backgroundColor = UIColor(red: 0.35, green: 0.72, blue: 1.0, alpha: 0.28)
        }, completion: { _ in
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
                self.highlightView.transform = .identity
                self.highlightView.backgroundColor = UIColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 0.14)
            }
        })
    }

    // MARK: - Manual Touch Surface Scrolling

    private func applyManualScrollDelta(_ delta: CGPoint) -> Bool {
        guard let scrollView = host?.browserRemoteInputControllerActiveScrollView else { return false }
        let current = scrollView.contentOffset
        let maxX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        let next = CGPoint(
            x: min(max(current.x + delta.x, 0), maxX),
            y: min(max(current.y + delta.y, 0), maxY)
        )
        scrollView.setContentOffset(next, animated: false)
        return current != next
    }

    private func stopManualScrollInertia() {
        manualScrollDisplayLink?.invalidate()
        manualScrollDisplayLink = nil
        manualScrollVelocity = .zero
        manualScrollLastTimestamp = 0
        manualScrollLastMovementTimestamp = 0
    }

    private func startManualScrollInertia(velocity: CGPoint) {
        stopManualScrollInertia()
        guard abs(velocity.x) >= 25 || abs(velocity.y) >= 25 else { return }
        manualScrollVelocity = velocity
        manualScrollLastTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(handleManualScrollDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        manualScrollDisplayLink = link
    }

    @objc private func handleManualScrollDisplayLink(_ link: CADisplayLink) {
        guard let host,
              !isCursorModeEnabled,
              !host.browserRemoteInputControllerTabOverviewVisible,
              !host.browserRemoteInputControllerTopBarFocusActive else {
            stopManualScrollInertia()
            return
        }
        if manualScrollLastTimestamp <= 0 {
            manualScrollLastTimestamp = link.timestamp
            return
        }
        let dt = link.timestamp - manualScrollLastTimestamp
        manualScrollLastTimestamp = link.timestamp

        let step = CGPoint(x: manualScrollVelocity.x * CGFloat(dt), y: manualScrollVelocity.y * CGFloat(dt))
        let moved = applyManualScrollDelta(step)
        let decay = pow(0.92, dt * 60.0)
        manualScrollVelocity = CGPoint(x: manualScrollVelocity.x * CGFloat(decay), y: manualScrollVelocity.y * CGFloat(decay))

        if !moved || (abs(manualScrollVelocity.x) < 10 && abs(manualScrollVelocity.y) < 10) {
            stopManualScrollInertia()
            host.browserRemoteInputControllerPersistSession()
        }
    }

    @objc private func handleManualScrollPan(_ recognizer: UIPanGestureRecognizer) {
        guard let host,
              let rootView,
              !isCursorModeEnabled,
              !host.browserRemoteInputControllerTabOverviewVisible,
              !host.browserRemoteInputControllerTopBarFocusActive else {
            return
        }

        if recognizer.state == .began {
            stopManualScrollInertia()
            hideNavigationHighlight()
        }

        let translation = recognizer.translation(in: rootView)
        if translation != .zero {
            _ = applyManualScrollDelta(CGPoint(x: -translation.x, y: -translation.y))
            recognizer.setTranslation(.zero, in: rootView)
            manualScrollLastMovementTimestamp = CACurrentMediaTime()
        }

        if recognizer.state == .ended {
            let elapsed = CACurrentMediaTime() - manualScrollLastMovementTimestamp
            let velocity = recognizer.velocity(in: rootView)
            if elapsed < 0.08 {
                startManualScrollInertia(velocity: CGPoint(x: -velocity.x, y: -velocity.y))
            } else {
                stopManualScrollInertia()
            }
            host.browserRemoteInputControllerPersistSession()
        } else if recognizer.state == .cancelled || recognizer.state == .failed {
            stopManualScrollInertia()
            host.browserRemoteInputControllerPersistSession()
        }
    }

    // MARK: - Presses Handling

    func handleGlobalSelectPressEndedNotification() {
        guard let host,
              host.browserRemoteInputControllerPresentedViewController == nil,
              !host.browserRemoteInputControllerTopBarFocusActive,
              (CACurrentMediaTime() - lastDirectSelectPressTimestamp) >= 0.15 else {
            return
        }
        handleSelectPressEnded()
    }

    func handleGlobalDPadPressEnded(type: UIPress.PressType) {
        _ = endDPadPress(ofType: type)
    }

    private func handleSelectPressEnded() {
        guard let host, host.browserRemoteInputControllerPresentedViewController == nil else { return }
        lastTouchLocation = CGPoint(x: -1, y: -1)
        let preferNav = !isCursorModeEnabled && !highlightView.isHidden
        if preferNav {
            pulseHighlightForSelection()
        }
        host.browserRemoteInputControllerHandlePrimaryAction(preferNavElement: preferNav)
    }

    func handlePressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let press = presses.first else { return }

        if Self.isArrowPress(press.type) && dpadControlActive {
            beginDPadPress(press)
        }

        if press.type == .playPause && playPauseHoldAllowed {
            playPauseHoldFired = false
            playPauseHoldWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.playPauseHoldAllowed else { return }
                self.playPauseHoldFired = true
                self.toggleCursorMode()
            }
            playPauseHoldWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.playPauseHoldDuration, execute: item)
        }
    }

    func handlePressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) -> Bool {
        guard let press = presses.first, let host else { return false }

        if press.type == .playPause {
            playPauseHoldWorkItem?.cancel()
            playPauseHoldWorkItem = nil
            if playPauseHoldFired {
                playPauseHoldFired = false
                return true
            }
        }

        let presented = host.browserRemoteInputControllerPresentedViewController
        if presented is UIAlertController && (press.type == .select || Self.isArrowPress(press.type)) {
            return false
        }

        if host.browserRemoteInputControllerTopBarFocusActive {
            if press.type == .menu || press.type == .downArrow {
                host.browserRemoteInputControllerDeactivateTopBarFocus()
                if !isCursorModeEnabled {
                    focusInitialNavigationTarget()
                }
                return true
            }
            if press.type == .playPause {
                return true
            }
            if press.type == .select || Self.isArrowPress(press.type) {
                return false
            }
        }

        if let presented, !(presented is UIAlertController) {
            if host.browserRemoteInputControllerTabOverviewVisible {
                if press.type == .menu {
                    host.browserRemoteInputControllerDismissTabOverview()
                    return true
                }
                if press.type == .playPause {
                    host.browserRemoteInputControllerHandleTabOverviewAlternateAction()
                    return true
                }
                return false
            }
            if press.type == .menu {
                presented.dismiss(animated: true)
                return true
            }
            return true
        }

        if endDPadPress(ofType: press.type) {
            return true
        }

        if press.type == .select {
            lastDirectSelectPressTimestamp = CACurrentMediaTime()
            handleSelectPressEnded()
            return true
        }

        if press.type == .upArrow && host.browserRemoteInputControllerCanActivateTopBarFocus {
            host.browserRemoteInputControllerActivateTopBarFocus()
            return true
        }

        if press.type == .menu {
            host.browserRemoteInputControllerHandleMenuPress()
            return true
        }

        if press.type == .playPause {
            if presented != nil {
                host.browserRemoteInputControllerHandlePlayPausePress()
                return true
            }
            let now = CACurrentMediaTime()
            if lastPlayPauseTimestamp > 0 && (now - lastPlayPauseTimestamp) < Self.playPauseDoublePressWindow {
                lastPlayPauseTimestamp = 0
                host.browserRemoteInputControllerHandleAdvancedMenuPress()
            } else {
                lastPlayPauseTimestamp = now
            }
            return true
        }

        return false
    }

    func handlePressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopDPadMovement()
        playPauseHoldWorkItem?.cancel()
        playPauseHoldWorkItem = nil
        playPauseHoldFired = false
    }

    // MARK: - D-Pad Control (Cursor & Spatial Navigation)

    private static func isArrowPress(_ type: UIPress.PressType) -> Bool {
        type == .upArrow || type == .downArrow || type == .leftArrow || type == .rightArrow
    }

    private static func direction(for type: UIPress.PressType) -> CGPoint {
        switch type {
        case .upArrow: return CGPoint(x: 0, y: -1)
        case .downArrow: return CGPoint(x: 0, y: 1)
        case .leftArrow: return CGPoint(x: -1, y: 0)
        case .rightArrow: return CGPoint(x: 1, y: 0)
        default: return .zero
        }
    }

    private var playPauseHoldAllowed: Bool {
        guard let host else { return false }
        return host.browserRemoteInputControllerPresentedViewController == nil &&
               !host.browserRemoteInputControllerTopBarFocusActive &&
               !host.browserRemoteInputControllerTabOverviewVisible
    }

    private var dpadCursorControlActive: Bool {
        guard let host, isCursorModeEnabled else { return false }
        return host.browserRemoteInputControllerPresentedViewController == nil &&
               !host.browserRemoteInputControllerTopBarFocusActive &&
               !host.browserRemoteInputControllerTabOverviewVisible
    }

    private var dpadNavigationControlActive: Bool {
        guard let host, !isCursorModeEnabled else { return false }
        return host.browserRemoteInputControllerPresentedViewController == nil &&
               !host.browserRemoteInputControllerTopBarFocusActive &&
               !host.browserRemoteInputControllerTabOverviewVisible
    }

    private var dpadControlActive: Bool {
        dpadCursorControlActive || dpadNavigationControlActive
    }

    private func setCursorOriginClamped(_ origin: CGPoint, updateHover: Bool = true) {
        let bounds = rootView?.bounds ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var rect = cursorView.frame
        rect.origin.x = min(max(origin.x, 0), bounds.width)
        rect.origin.y = min(max(origin.y, 0), bounds.height)
        cursorView.frame = rect
        if updateHover && isCursorModeEnabled {
            scheduleHoverStateUpdate(for: rect.origin)
        }
    }

    private func moveCursor(by delta: CGPoint) {
        let origin = cursorView.frame.origin
        setCursorOriginClamped(CGPoint(x: origin.x + delta.x, y: origin.y + delta.y))
    }

    /// Throttled & coalesced async hover check so cursor motion stays 60fps.
    private func scheduleHoverStateUpdate(for point: CGPoint) {
        pendingHoverPoint = point
        let now = CACurrentMediaTime()
        guard !hoverCheckInProgress, (now - lastHoverCheckTime) >= Self.hoverThrottleInterval else { return }
        runNextHoverCheck()
    }

    private func runNextHoverCheck() {
        guard let point = pendingHoverPoint, isCursorModeEnabled else { return }
        pendingHoverPoint = nil
        hoverCheckInProgress = true
        lastHoverCheckTime = CACurrentMediaTime()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let isLink = await self.host?.browserRemoteInputControllerHoverState(atCursorPoint: point) ?? false
            self.cursorView.image = isLink ? Self.pointerCursorImage : Self.defaultCursorImage
            self.hoverCheckInProgress = false
            if self.pendingHoverPoint != nil {
                self.runNextHoverCheck()
            }
        }
    }

    private func stopDPadMovement() {
        dpadDisplayLink?.invalidate()
        dpadDisplayLink = nil
        dpadPressHeld = false
        dpadHeldType = nil
        dpadDidScroll = false
        dpadPressBeganAtTopEdge = false
        dpadScrolling = false
        dpadPendingScroll = 0
        dpadLastPushTime = 0
    }

    private func beginDPadPress(_ press: UIPress) {
        stopDPadMovement()
        let dir = Self.direction(for: press.type)
        dpadHeldType = press.type
        dpadPressHeld = true
        dpadHoldStart = CACurrentMediaTime()
        dpadLastTimestamp = 0
        dpadLastNavTime = dpadHoldStart

        if isCursorModeEnabled {
            dpadPressBeganAtTopEdge = (press.type == .upArrow && cursorView.frame.minY <= Self.dpadEdgeMargin)
            moveCursor(by: CGPoint(x: dir.x * Self.dpadTapStep, y: dir.y * Self.dpadTapStep))
        } else {
            triggerNavigationStep(for: press.type)
        }

        let link = CADisplayLink(target: self, selector: #selector(handleDPadDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        dpadDisplayLink = link
    }

    private func triggerNavigationStep(for type: UIPress.PressType) {
        guard !dpadNavStepInProgress else { return }
        dpadNavStepInProgress = true
        let direction = Self.direction(for: type)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.dpadNavStepInProgress = false
                self.dpadLastNavTime = CACurrentMediaTime()
            }

            // Allow scrolling in all directions; if Up hits the top edge with nothing above, hand off to Top Bar.
            let result = await self.host?.browserRemoteInputControllerNavigate(inDirection: direction, allowScroll: true)
            guard let result else { return }

            if result.found {
                self.setCursorOriginClamped(result.viewPoint, updateHover: false)
                self.showNavigationHighlight(for: result.viewRect, previewText: result.previewText)
                if result.scrolled {
                    self.dpadDidScroll = true
                }
            } else if result.scrolled {
                self.dpadDidScroll = true
                self.hideNavigationHighlight()
            } else if type == .upArrow,
                      result.atTopEdge,
                      self.host?.browserRemoteInputControllerCanActivateTopBarFocus == true {
                self.stopDPadMovement()
                self.host?.browserRemoteInputControllerActivateTopBarFocus()
            }
        }
    }

    @objc private func handleDPadDisplayLink(_ link: CADisplayLink) {
        guard dpadControlActive, dpadPressHeld, let heldType = dpadHeldType else {
            stopDPadMovement()
            return
        }

        if dpadLastTimestamp <= 0 {
            dpadLastTimestamp = link.timestamp
            return
        }
        let dt = min(link.timestamp - dpadLastTimestamp, 0.1)
        dpadLastTimestamp = link.timestamp

        let now = CACurrentMediaTime()
        let held = now - dpadHoldStart
        guard held >= Self.dpadHoldDelay else { return }

        if !isCursorModeEnabled {
            let ramp = min((held - Self.dpadHoldDelay) / Self.navRepeatRampDuration, 1.0)
            let interval = Self.navRepeatStartInterval - (Self.navRepeatStartInterval - Self.navRepeatMinInterval) * ramp
            if !dpadNavStepInProgress && (now - dpadLastNavTime) >= interval {
                triggerNavigationStep(for: heldType)
            }
            return
        }

        let ramp = min((held - Self.dpadHoldDelay) / Self.dpadRampDuration, 1.0)
        let speed = Self.dpadMinSpeed + (Self.dpadMaxSpeed - Self.dpadMinSpeed) * CGFloat(ramp)
        let dir = Self.direction(for: heldType)

        dpadPendingScroll += speed * CGFloat(dt)
        let pushInterval = dpadScrolling ? Self.pushScrollInterval : Self.pushProbeInterval
        if !dpadPushInProgress && (now - dpadLastPushTime) >= pushInterval {
            let scrollAmount = dpadPendingScroll
            dpadPendingScroll = 0
            dpadLastPushTime = now
            dpadPushInProgress = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let scrolled = await self.host?.browserRemoteInputControllerPushScroll(inDirection: dir, amount: scrollAmount) ?? false
                self.dpadPushInProgress = false
                self.dpadScrolling = scrolled
                if scrolled {
                    self.dpadDidScroll = true
                }
            }
        }
        if dpadScrolling { return }
        moveCursor(by: CGPoint(x: dir.x * speed * CGFloat(dt), y: dir.y * speed * CGFloat(dt)))
    }

    private func endDPadPress(ofType pressType: UIPress.PressType) -> Bool {
        guard dpadHeldType == pressType else { return false }
        let didScroll = dpadDidScroll
        let activateTopBar = pressType == .upArrow &&
                             dpadPressBeganAtTopEdge &&
                             !didScroll &&
                             (host?.browserRemoteInputControllerCanActivateTopBarFocus == true)
        stopDPadMovement()

        if activateTopBar {
            host?.browserRemoteInputControllerActivateTopBarFocus()
        } else if didScroll {
            host?.browserRemoteInputControllerPersistSession()
        }
        return true
    }

    // MARK: - Indirect Touch Surface (Cursor Mode)

    func handleTouchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) -> Bool {
        guard let host,
              !host.browserRemoteInputControllerTopBarFocusActive,
              !host.browserRemoteInputControllerTabOverviewVisible,
              isCursorModeEnabled else {
            return false
        }
        lastTouchLocation = CGPoint(x: -1, y: -1)
        return true
    }

    func handleTouchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) -> Bool {
        guard let host,
              !host.browserRemoteInputControllerTopBarFocusActive,
              !host.browserRemoteInputControllerTabOverviewVisible,
              isCursorModeEnabled else {
            return false
        }
        guard let touch = touches.first else { return true }
        let targetView = host.browserRemoteInputControllerActiveScrollView ?? rootView
        let location = touch.location(in: targetView)

        if lastTouchLocation.x == -1 && lastTouchLocation.y == -1 {
            lastTouchLocation = location
        } else {
            let delta = CGPoint(x: location.x - lastTouchLocation.x, y: location.y - lastTouchLocation.y)
            moveCursor(by: delta)
            lastTouchLocation = location
        }
        return true
    }

    func handleTouchesEnded() {
        lastTouchLocation = CGPoint(x: -1, y: -1)
    }
}
