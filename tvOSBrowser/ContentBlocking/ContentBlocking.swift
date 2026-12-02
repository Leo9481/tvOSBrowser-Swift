import CryptoKit
import Foundation
import UIKit

extension Notification.Name {
    static let contentBlockerSettingsDidChange = Notification.Name("ContentBlockerSettingsDidChange")
}

/// What the browser can block. Each has its own switch.
enum BlockCategory: String, CaseIterable, Sendable {
    case ads
    case trackers
    case cookieBanners = "cookie_banners"
}

/// The key a site's own switches are stored under: the host without `www.`.
func blockingSiteKey(_ host: String) -> String {
    var key = host.lowercased()
    while key.hasSuffix(".") { key.removeLast() }
    if key.hasPrefix("www.") { key.removeFirst(4) }
    return key
}

/// The three switches in Settings, and the sites where one of them is turned
/// off from the browser menu. A site can only turn off what Settings has on.
struct ContentBlockingSettings: Equatable, Sendable {
    var ads = true
    var trackers = true
    var cookieBanners = true
    var offForSites: [BlockCategory: Set<String>] = [:]

    func isOn(_ category: BlockCategory) -> Bool {
        switch category {
        case .ads: return ads
        case .trackers: return trackers
        case .cookieBanners: return cookieBanners
        }
    }

    /// On in Settings and not turned off for the site of `host`.
    func isOn(_ category: BlockCategory, host: String?) -> Bool {
        guard isOn(category) else { return false }
        guard let host, !host.isEmpty else { return true }
        return !(offForSites[category] ?? []).contains(blockingSiteKey(host))
    }

    func with(_ category: BlockCategory, on: Bool) -> ContentBlockingSettings {
        var copy = self
        switch category {
        case .ads: copy.ads = on
        case .trackers: copy.trackers = on
        case .cookieBanners: copy.cookieBanners = on
        }
        return copy
    }

    func withSite(_ category: BlockCategory, host: String, on: Bool) -> ContentBlockingSettings {
        var copy = self
        let site = blockingSiteKey(host)
        var sites = copy.offForSites[category] ?? []
        if on { sites.remove(site) } else { sites.insert(site) }
        copy.offForSites[category] = sites
        return copy
    }

    /// Every switch that is on in Settings is off for this site.
    func allOff(for host: String) -> Bool {
        let active = BlockCategory.allCases.filter { isOn($0) }
        return !active.isEmpty && !active.contains { isOn($0, host: host) }
    }

    var cookieBannerSitesOff: Set<String> { offForSites[.cookieBanners] ?? [] }
}

/// One of the filter lists, as shipped and as downloaded.
enum FilterList: String, CaseIterable, Sendable {
    case easylist
    case easyprivacy
    // uBlock Origin's own lists (uBlockOrigin/uAssets, GPLv3), meant to be
    // used along EasyList and EasyPrivacy. Fetched by CI at build time and
    // daily by the app; a build without them still blocks with the two above.
    case ublockFilters = "ublock-filters"
    case ublockBadware = "ublock-badware"
    case ublockQuickFixes = "ublock-quick-fixes"
    case ublockPrivacy = "ublock-privacy"
    case ublockUnbreak = "ublock-unbreak"
    // Domain lists, as uBlock Origin and DNS blockers use them: hosts of ad
    // networks, trackers and device telemetry the lists above leave out.
    case peterLowe = "peter-lowe"
    case hageziLight = "hagezi-light"

    var url: URL {
        switch self {
        case .easylist: return URL(string: "https://easylist.to/easylist/easylist.txt")!
        case .easyprivacy: return URL(string: "https://easylist.to/easylist/easyprivacy.txt")!
        case .ublockFilters: return URL(string: "https://ublockorigin.github.io/uAssets/filters/filters.txt")!
        case .ublockBadware: return URL(string: "https://ublockorigin.github.io/uAssets/filters/badware.txt")!
        case .ublockQuickFixes: return URL(string: "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt")!
        case .ublockPrivacy: return URL(string: "https://ublockorigin.github.io/uAssets/filters/privacy.txt")!
        case .ublockUnbreak: return URL(string: "https://ublockorigin.github.io/uAssets/filters/unbreak.txt")!
        case .peterLowe: return URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext")!
        case .hageziLight: return URL(string: "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/light.txt")!
        }
    }

    var categories: [BlockCategory] {
        switch self {
        case .easylist, .ublockFilters, .ublockBadware, .ublockQuickFixes, .peterLowe: return [.ads]
        case .easyprivacy, .ublockPrivacy, .hageziLight: return [.trackers]
        case .ublockUnbreak: return [.ads, .trackers]
        }
    }

    var isDomainList: Bool { [.easylist, .easyprivacy, .peterLowe, .hageziLight].contains(self) }
    var isUBlockOrigin: Bool { rawValue.hasPrefix("ublock-") }
}

/// When to download fresh lists, and which downloads to trust.
enum FilterListUpdates {
    static let interval: TimeInterval = 24 * 60 * 60
    static let maxBytes = 16 * 1024 * 1024
    static let minRules = 1_000

    static func isDue(lastUpdate: Date?, now: Date) -> Bool {
        guard let lastUpdate else { return true }
        return now.timeIntervalSince(lastUpdate) >= interval || lastUpdate > now
    }

    static func accept(_ text: String, for list: FilterList) -> String? {
        if list.isDomainList { return accept(text) != nil ? text : nil }
        guard text.hasPrefix("! Title:") || text.hasPrefix("[Adblock") else { return nil }
        let rules = text.split(separator: "\n").filter { !$0.hasPrefix("!") }.count
        return rules >= 20 ? text : nil
    }

    static func accept(_ text: String) -> BlockList? {
        guard text.hasPrefix("[Adblock") else { return nil }
        let list = BlockList.parse(text)
        return list.ruleCount >= minRules ? list : nil
    }

    static func chooseList(bundled: BlockList?, downloaded: BlockList?) -> BlockList? {
        guard let downloaded else { return bundled }
        guard let bundled else { return downloaded }
        guard let bundledVersion = bundled.version, let downloadedVersion = downloaded.version else { return downloaded }
        return downloadedVersion >= bundledVersion ? downloaded : bundled
    }

    static func displayDate(_ lastModified: String) -> String? {
        let parts = lastModified.split(separator: " ").prefix(3)
        return parts.count == 3 ? parts.joined(separator: " ") : nil
    }
}

/// Wraps the autoconsent bundle so it does nothing on the sites in `skip`.
func consentScriptSource(bundle: String, skip: Set<String>) -> String {
    let sites = skip.sorted()
        .map { "\"" + $0.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "") + "\"" }
        .joined(separator: ",")
    return """
    (function () {
      var skip = [\(sites)];
      var host = location.hostname;
      try {
        var a = location.ancestorOrigins;
        if (a && a.length) host = new URL(a[a.length - 1]).hostname;
      } catch (e) {}
      host = host.toLowerCase().replace(/^www\\./, '');
      if (skip.indexOf(host) !== -1) return;
    \(bundle)
    })();
    """
}

/// What one web view should have: which compiled rule lists (by identifier),
/// and which sites the cookie banner script skips (nil: no script at all).
struct BlockingConfiguration: Equatable {
    var ruleLists: [String]
    var consentSkip: Set<String>?
}

/// The app's content blocker: the switches, the parsed lists and their
/// compiled WebKit rule list identifiers (resolved via `BrowserWebKitRuntimeShim`).
@MainActor
final class ContentBlocker {
    static let shared = ContentBlocker()

    private static let ruleListPrefix = "tvb-"

    private(set) var settings = ContentBlockingSettings()
    /// EasyList's own date, for menu status / toasts.
    private(set) var lastModified: String?

    private var lists: [FilterList: BlockList] = [:]
    /// Identifiers of compiled lists currently cached in `BrowserWebKitRuntimeShim`.
    private var ruleLists: [BlockCategory: [String]] = [:]
    private var consentBundle: String?
    private let defaults: UserDefaults
    private var started = false
    private var updating = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func start() {
        guard !started else { return }
        started = true
        settings = loadSettings()
        Task {
            await restoreCompiledLists()
            consentBundle = await Task.detached(priority: .userInitiated) {
                Bundle.main.url(forResource: "autoconsent", withExtension: "js")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }.value
            await loadLists()
            await updateIfDue()
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.updateIfDue() }
            }
        }
    }

    /// Forces an immediate filter-list update check by clearing the saved update date.
    func forceUpdateLists() async -> String? {
        defaults.removeObject(forKey: Keys.updatedAt)
        await updateIfDue()
        return lastModified
    }

    private func updateIfDue() async {
        guard !updating else { return }
        let last = defaults.string(forKey: Keys.updatedAt)
            .flatMap(Double.init)
            .map(Date.init(timeIntervalSince1970:))
        guard settings.ads || settings.trackers,
              FilterListUpdates.isDue(lastUpdate: last, now: Date()) else { return }
        updating = true
        defer { updating = false }
        let result = await Self.downloadLists()
        if result.checked {
            defaults.set(String(Date().timeIntervalSince1970), forKey: Keys.updatedAt)
        }
        if result.changed {
            await loadLists()
        }
    }

    /// Restores the compiled lists from last launch into the shim's in-memory cache.
    private func restoreCompiledLists() async {
        guard ruleLists.isEmpty else { return }
        var restored: [BlockCategory: [String]] = [:]
        for category in [BlockCategory.ads, .trackers] {
            let ids = defaults.string(forKey: Keys.compiled(category))?
                .split(separator: "\n").map(String.init) ?? []
            var validIDs: [String] = []
            for id in ids {
                guard await BrowserWebView.ruleListExists(identifier: id) else {
                    validIDs = []
                    break
                }
                validIDs.append(id)
            }
            if !validIDs.isEmpty {
                restored[category] = validIDs
            }
        }
        if ruleLists.isEmpty, !restored.isEmpty {
            ruleLists = restored
        }
    }

    func update(_ settings: ContentBlockingSettings) {
        self.settings = settings
        saveSettings(settings)
        NotificationCenter.default.post(name: .contentBlockerSettingsDidChange, object: self)
    }

    /// True when a new window to `url`, opened by a page on `openerHost`, is
    /// an ad by the lists of a switch that is on for that page.
    func blocksPopup(_ url: URL, openerHost: String?) -> Bool {
        guard let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return lists.contains { entry in
            entry.key.categories.contains { settings.isOn($0, host: openerHost) }
                && entry.value.blocksPopup(host: host, openerHost: openerHost)
        }
    }

    /// What a web view needs for a page on `host`; `original` turns blocking off.
    func configuration(host: String?, original: Bool) -> BlockingConfiguration {
        if original { return BlockingConfiguration(ruleLists: [], consentSkip: nil) }
        let wanted = [BlockCategory.ads, .trackers]
            .filter { settings.isOn($0, host: host) }
            .flatMap { ruleLists[$0] ?? [] }
        let skip = settings.isOn(.cookieBanners) && consentBundle != nil ? settings.cookieBannerSitesOff : nil
        return BlockingConfiguration(ruleLists: wanted, consentSkip: skip)
    }

    /// Synchronous: resets content blocking (preserving base scripts like `window.__tvNav`),
    /// attaches cached rule lists, and adds the cookie-banner script if enabled.
    func apply(_ configuration: BlockingConfiguration, to webView: BrowserWebView) {
        webView.resetContentBlocking()
        for identifier in configuration.ruleLists {
            webView.addContentRuleList(withIdentifier: identifier)
        }
        if let skip = configuration.consentSkip, let consentBundle {
            webView.addUserScript(
                consentScriptSource(bundle: consentBundle, skip: skip),
                mainFrameOnly: false,
                contentWorld: nil
            )
        }
    }

    // MARK: - Lists

    private func loadLists() async {
        var texts: [FilterList: String] = [:]
        var loaded: [FilterList: BlockList] = [:]
        for list in FilterList.allCases {
            guard let read = await Task.detached(priority: .utility, operation: { Self.readList(list) }).value else { continue }
            texts[list] = read.text
            loaded[list] = read.domains
        }
        lists = loaded
        lastModified = loaded[.easylist]?.lastModified

        // Cosmetic filtering & uBO scriptlets via adblock-rust.
        let cosmeticLists = FilterList.allCases.filter { $0.categories.contains(.ads) || $0 == .ublockPrivacy }
        let trusted = cosmeticLists.filter(\.isUBlockOrigin).compactMap { texts[$0] }.joined(separator: "\n")
        let cosmetic = cosmeticLists.filter { !$0.isUBlockOrigin }.compactMap { texts[$0] }.joined(separator: "\n")
        if !cosmetic.isEmpty || !trusted.isEmpty {
            let scriptlets = await Task.detached(priority: .utility) {
                Bundle.main.url(forResource: "scriptlets", withExtension: "json")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }.value
            CosmeticEngine.shared.load(trusted: trusted, cosmetic, resources: scriptlets)
        }

        var compiled: [BlockCategory: [String]] = [:]
        for category in [BlockCategory.ads, .trackers] {
            let sources = FilterList.allCases.compactMap { list -> RuleSource? in
                guard list.categories.contains(category), let text = texts[list], let domains = loaded[list] else { return nil }
                return RuleSource(list: list, text: text, domains: domains)
            }
            guard !sources.isEmpty else { continue }
            compiled[category] = await Self.compileRuleLists(for: category, sources)
        }

        for (category, ids) in compiled where !ids.isEmpty {
            ruleLists[category] = ids
            defaults.set(ids.joined(separator: "\n"), forKey: Keys.compiled(category))
        }
        await Self.removeStaleRuleLists(keeping: Set(ruleLists.values.joined()))
    }

    private struct RuleSource: Sendable {
        let list: FilterList
        let text: String
        let domains: BlockList
    }

    private nonisolated static func readList(_ list: FilterList) -> (text: String, domains: BlockList)? {
        let bundledText = Bundle.main.url(forResource: list.rawValue, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let downloadedText = (try? String(contentsOf: downloadedFile(list), encoding: .utf8))
            .flatMap { FilterListUpdates.accept($0, for: list) }
        let bundled = bundledText.map { BlockList.parse($0) }
        let downloaded = downloadedText.map { BlockList.parse($0) }
        guard let chosen = FilterListUpdates.chooseList(bundled: bundled, downloaded: downloaded) else { return nil }
        if let downloaded, let downloadedText,
           chosen.version == downloaded.version,
           chosen.lastModified == downloaded.lastModified,
           chosen.ruleCount == downloaded.ruleCount {
            return (downloadedText, chosen)
        }
        guard let bundledText else { return nil }
        return (bundledText, chosen)
    }

    private nonisolated static let maxRulesPerList = 149_000

    private static func compileRuleLists(for category: BlockCategory, _ sources: [RuleSource]) async -> [String] {
        let hash = await Task.detached(priority: .utility) { () -> String in
            var hasher = SHA256()
            hasher.update(data: Data("v\(NetworkFilters.version)".utf8))
            for source in sources {
                hasher.update(data: Data(source.list.rawValue.utf8))
                hasher.update(data: Data(source.text.utf8))
            }
            return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }.value
        let prefix = "\(ruleListPrefix)\(category.rawValue)-\(hash)-"

        // Already compiled: look up every part in order (and warm the shim's cache).
        var found: [String] = []
        while await BrowserWebView.ruleListExists(identifier: prefix + String(found.count)) {
            found.append(prefix + String(found.count))
        }
        if !found.isEmpty { return found }
        let fallback = prefix + "domains"
        if await BrowserWebView.ruleListExists(identifier: fallback) { return [fallback] }

        let parts = await Task.detached(priority: .utility) { () -> [String] in
            var blocks: [String] = []
            var exceptions: [String] = []
            for source in sources {
                blocks += source.domains.blockRules()
                exceptions += source.domains.exceptionRules()
            }
            for source in sources {
                for rule in NetworkFilters.rules(in: source.text) {
                    if rule.exception { exceptions.append(rule.json) } else { blocks.append(rule.json) }
                }
            }
            if category == .ads { blocks += NetworkFilters.builtInAds.map(\.json) }
            var seen = Set<String>()
            blocks = blocks.filter { seen.insert($0).inserted }
            exceptions = exceptions.filter { seen.insert($0).inserted }
            let room = max(10_000, maxRulesPerList - exceptions.count)
            var parts: [String] = []
            var start = 0
            repeat {
                let chunk = blocks[start..<min(start + room, blocks.count)]
                parts.append("[" + (Array(chunk) + exceptions).joined(separator: ",") + "]")
                start += room
            } while start < blocks.count
            return parts
        }.value

        var compiled: [String] = []
        for (index, json) in parts.enumerated() {
            let id = prefix + String(index)
            let result = await BrowserWebView.compileRuleList(identifier: id, json: json)
            guard result.ok else {
                NSLog("Content blocking: %@ part %d failed: %@", category.rawValue, index, result.error ?? "unknown")
                compiled = []
                break
            }
            compiled.append(id)
        }
        if !compiled.isEmpty { return compiled }

        // Fallback to domain rules only.
        NSLog("Content blocking: %@ pattern rules refused, using domain rules only", category.rawValue)
        for index in parts.indices {
            await BrowserWebView.removeRuleList(identifier: prefix + String(index))
        }
        let json = await Task.detached(priority: .utility) { () -> String in
            var seen = Set<String>()
            let blocks = sources.flatMap { $0.domains.blockRules() }.filter { seen.insert($0).inserted }
            let exceptions = sources.flatMap { $0.domains.exceptionRules() }.filter { seen.insert($0).inserted }
            return "[" + (blocks + exceptions).joined(separator: ",") + "]"
        }.value
        let fallbackResult = await BrowserWebView.compileRuleList(identifier: fallback, json: json)
        return fallbackResult.ok ? [fallback] : []
    }

    private static func removeStaleRuleLists(keeping current: Set<String>) async {
        guard !current.isEmpty else { return }
        let available = await BrowserWebView.availableRuleListIdentifiers()
        for old in available where old.hasPrefix(ruleListPrefix) && !current.contains(old) {
            await BrowserWebView.removeRuleList(identifier: old)
        }
    }

    private nonisolated static func downloadLists() async -> (checked: Bool, changed: Bool) {
        let folder = downloadedFile(.easylist).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        var checked = false
        var changed = false
        for list in FilterList.allCases {
            let file = downloadedFile(list)
            let haveFile = FileManager.default.fileExists(atPath: file.path)
            let etag = haveFile ? defaults.string(forKey: "content_blocking_etag_\(list.rawValue)") : nil
            let modified = haveFile ? defaults.string(forKey: "content_blocking_modified_\(list.rawValue)") : nil
            switch await fetch(list.url, etag: etag, lastModified: modified) {
            case .notModified:
                checked = true
            case .fetched(let text, let newEtag, let newModified):
                checked = true
                guard FilterListUpdates.accept(text, for: list) != nil else { continue }
                guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { continue }
                defaults.set(newEtag, forKey: "content_blocking_etag_\(list.rawValue)")
                defaults.set(newModified, forKey: "content_blocking_modified_\(list.rawValue)")
                changed = true
            case .failed:
                continue
            }
        }
        return (checked, changed)
    }

    private enum FetchResult {
        case notModified
        case fetched(text: String, etag: String?, lastModified: String?)
        case failed
    }

    private nonisolated static func fetch(_ url: URL, etag: String?, lastModified: String?) async -> FetchResult {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request),
              let http = response as? HTTPURLResponse else { return .failed }
        if http.statusCode == 304 { return .notModified }
        guard http.statusCode == 200,
              response.expectedContentLength <= Int64(FilterListUpdates.maxBytes) else { return .failed }
        let newEtag = http.value(forHTTPHeaderField: "ETag")
        let newModified = http.value(forHTTPHeaderField: "Last-Modified")
        guard let text = await read(bytes, expected: response.expectedContentLength) else { return .failed }
        return .fetched(text: text, etag: newEtag, lastModified: newModified)
    }

    private nonisolated static func read(_ bytes: URLSession.AsyncBytes, expected: Int64) async -> String? {
        var data = Data()
        data.reserveCapacity(max(0, Int(min(expected, Int64(FilterListUpdates.maxBytes)))))
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > FilterListUpdates.maxBytes {
                    bytes.task.cancel()
                    return nil
                }
            }
        } catch {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// tvOS allows writing only to Caches (which the system may purge).
    private nonisolated static func downloadedFile(_ list: FilterList) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("content-blocking", isDirectory: true)
            .appendingPathComponent("\(list.rawValue).txt")
    }

    // MARK: - Settings storage

    private enum Keys {
        static let updatedAt = "content_blocking_lists_updated_at"
        static func compiled(_ category: BlockCategory) -> String { "content_blocking_compiled_\(category.rawValue)" }
        static func on(_ category: BlockCategory) -> String { "content_blocking_\(category.rawValue)" }
        static func sites(_ category: BlockCategory) -> String { "content_blocking_off_for_sites_\(category.rawValue)" }
    }

    private func loadSettings() -> ContentBlockingSettings {
        var loaded = ContentBlockingSettings()
        for category in BlockCategory.allCases {
            let key = Keys.on(category)
            let on = defaults.object(forKey: key) != nil ? defaults.bool(forKey: key) : true
            loaded = loaded.with(category, on: on)
            let sites = defaults.string(forKey: Keys.sites(category))?
                .split(separator: "\n").map(String.init) ?? []
            loaded.offForSites[category] = Set(sites)
        }
        return loaded
    }

    private func saveSettings(_ settings: ContentBlockingSettings) {
        for category in BlockCategory.allCases {
            defaults.set(settings.isOn(category), forKey: Keys.on(category))
            let sites = (settings.offForSites[category] ?? []).sorted().joined(separator: "\n")
            defaults.set(sites, forKey: Keys.sites(category))
        }
    }
}
