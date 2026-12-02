import Foundation

@MainActor
final class BrowserSessionStore {
    private enum Keys {
        static let session = "BrowserSession"
        static let tabs = "tabs"
        static let activeTabIndex = "activeTabIndex"
        static let version = "version"
        static let savedURLToReopen = "savedURLtoReopen"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func restoreSession(into viewModel: BrowserViewModel) -> Bool {
        guard let session = defaults.dictionary(forKey: Keys.session),
              let tabRepresentations = session[Keys.tabs] as? [[String: Any]],
              !tabRepresentations.isEmpty else {
            return false
        }

        let tabs = tabRepresentations.map { BrowserTabViewModel(sessionRepresentation: $0) }
        guard !tabs.isEmpty else {
            return false
        }

        let activeIndex = (session[Keys.activeTabIndex] as? NSNumber)?.intValue ?? 0
        viewModel.restoreTabs(tabs, activeTabIndex: activeIndex)
        return true
    }

    func saveSession(for viewModel: BrowserViewModel) {
        guard !viewModel.tabs.isEmpty else {
            defaults.removeObject(forKey: Keys.session)
            return
        }

        let session: [String: Any] = [
            Keys.version: 1,
            Keys.activeTabIndex: viewModel.activeTabIndex ?? 0,
            Keys.tabs: viewModel.tabs.map(\.sessionRepresentation),
        ]
        defaults.set(session, forKey: Keys.session)
    }

    func consumeSavedURLToReopenRequest(using navigationService: BrowserNavigationService) -> URLRequest? {
        guard let savedURLString = defaults.string(forKey: Keys.savedURLToReopen),
              !savedURLString.isEmpty else {
            return nil
        }
        defaults.removeObject(forKey: Keys.savedURLToReopen)
        return navigationService.request(forURLString: savedURLString)
    }
}
