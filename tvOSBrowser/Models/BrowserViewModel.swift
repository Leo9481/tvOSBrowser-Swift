import Foundation

@MainActor
final class BrowserViewModel {
    static let defaultTextFontSize: Int = 100
    static let minimumTextFontSize: Int = 50
    static let maximumTextFontSize: Int = 200
    static let maximumTabCount: Int = 8

    private(set) var tabs: [BrowserTabViewModel] = []
    private(set) var activeTabIndex: Int?
    var topNavigationBarVisible: Bool = true
    var fullscreenVideoPlaybackEnabled: Bool = false

    var textFontSize: Int = BrowserViewModel.defaultTextFontSize {
        didSet {
            let clamped = min(Self.maximumTextFontSize, max(Self.minimumTextFontSize, textFontSize))
            if textFontSize != clamped {
                textFontSize = clamped
            }
        }
    }

    var activeTab: BrowserTabViewModel? {
        guard let index = activeTabIndex, tabs.indices.contains(index) else {
            return nil
        }
        return tabs[index]
    }

    @discardableResult
    func addTab() -> BrowserTabViewModel? {
        guard tabs.count < Self.maximumTabCount else {
            return nil
        }
        let tab = BrowserTabViewModel()
        tabs.append(tab)
        activeTabIndex = tabs.count - 1
        return tab
    }

    @discardableResult
    func ensureActiveTab() -> BrowserTabViewModel? {
        activeTab ?? addTab()
    }

    @discardableResult
    func removeTab(at index: Int) -> BrowserTabViewModel? {
        guard tabs.indices.contains(index) else {
            return nil
        }
        let removed = tabs.remove(at: index)
        if tabs.isEmpty {
            activeTabIndex = nil
        } else if let current = activeTabIndex {
            if index == current {
                activeTabIndex = min(index, tabs.count - 1)
            } else if index < current {
                activeTabIndex = current - 1
            }
        }
        return removed
    }

    func restoreTabs(_ restoredTabs: [BrowserTabViewModel], activeTabIndex index: Int) {
        tabs = Array(restoredTabs.prefix(Self.maximumTabCount))
        guard !tabs.isEmpty else {
            activeTabIndex = nil
            return
        }
        activeTabIndex = tabs.indices.contains(index) ? index : 0
    }

    func switchToTab(at index: Int) {
        guard tabs.indices.contains(index) else {
            return
        }
        activeTabIndex = index
    }
}
