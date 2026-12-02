import Foundation

@MainActor
final class BrowserPreferencesStore {
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private enum Keys {
        static let userAgent = "UserAgent"
        static let mobileMode = "MobileMode"
        static let showTopNavigationBar = "ShowTopNavigationBar"
        static let textFontSize = "TextFontSize"
        static let enableFullscreenVideoPlayback = "EnableFullscreenVideoPlayback"
        static let scalePagesToFit = "ScalePagesToFit"
        static let dontShowHintsOnLaunch = "DontShowHintsOnLaunch"
        static let homepage = "homepage"
        static let favorites = "FAVORITES"
        static let history = "HISTORY"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func ensureUserAgentConsistency() {
        if let existing = defaults.string(forKey: Keys.userAgent), !existing.isEmpty {
            return
        }
        userAgent = mobileModeEnabled ? Self.mobileUserAgent : Self.desktopUserAgent
    }

    var userAgent: String {
        get {
            if let existing = defaults.string(forKey: Keys.userAgent), !existing.isEmpty {
                return existing
            }
            return mobileModeEnabled ? Self.mobileUserAgent : Self.desktopUserAgent
        }
        set {
            defaults.set(newValue, forKey: Keys.userAgent)
        }
    }

    var mobileModeEnabled: Bool {
        get { defaults.bool(forKey: Keys.mobileMode) }
        set { defaults.set(newValue, forKey: Keys.mobileMode) }
    }

    var topNavigationBarVisible: Bool {
        get {
            guard defaults.object(forKey: Keys.showTopNavigationBar) != nil else {
                return true
            }
            return defaults.bool(forKey: Keys.showTopNavigationBar)
        }
        set {
            defaults.set(newValue, forKey: Keys.showTopNavigationBar)
        }
    }

    var textFontSize: Int {
        get {
            guard let value = defaults.object(forKey: Keys.textFontSize) as? Int else {
                return BrowserViewModel.defaultTextFontSize
            }
            return min(BrowserViewModel.maximumTextFontSize, max(BrowserViewModel.minimumTextFontSize, value))
        }
        set {
            let clamped = min(BrowserViewModel.maximumTextFontSize, max(BrowserViewModel.minimumTextFontSize, newValue))
            defaults.set(clamped, forKey: Keys.textFontSize)
        }
    }

    var fullscreenVideoPlaybackEnabled: Bool {
        get { defaults.bool(forKey: Keys.enableFullscreenVideoPlayback) }
        set { defaults.set(newValue, forKey: Keys.enableFullscreenVideoPlayback) }
    }

    var scalePagesToFit: Bool {
        get { defaults.bool(forKey: Keys.scalePagesToFit) }
        set { defaults.set(newValue, forKey: Keys.scalePagesToFit) }
    }

    var dontShowHintsOnLaunch: Bool {
        get { defaults.bool(forKey: Keys.dontShowHintsOnLaunch) }
        set { defaults.set(newValue, forKey: Keys.dontShowHintsOnLaunch) }
    }

    var homePageURLString: String {
        get { defaults.string(forKey: Keys.homepage) ?? "" }
        set { defaults.set(newValue, forKey: Keys.homepage) }
    }

    var favorites: [[String]] {
        get { defaults.array(forKey: Keys.favorites) as? [[String]] ?? [] }
        set { defaults.set(newValue, forKey: Keys.favorites) }
    }

    var history: [[String]] {
        get { defaults.array(forKey: Keys.history) as? [[String]] ?? [] }
        set { defaults.set(newValue, forKey: Keys.history) }
    }
}
