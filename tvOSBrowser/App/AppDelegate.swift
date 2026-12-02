import UIKit

@main
@MainActor
final class AppDelegate: UIResponder, UIApplicationDelegate {
    private static let cookieDefaultsKey = "ApplicationCookie"
    var window: UIWindow?

    private func restoreCookiesFromDefaults() {
        guard let data = UserDefaults.standard.data(forKey: Self.cookieDefaultsKey), !data.isEmpty else { return }
        Task { @MainActor in
            await BrowserWebView.restoreCookies(from: data)
        }
    }

    private func saveCookiesToDefaults() {
        Task { @MainActor in
            if let data = await BrowserWebView.cookieDataRepresentation() {
                UserDefaults.standard.set(data, forKey: Self.cookieDefaultsKey)
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let preferences = BrowserPreferencesStore()
        preferences.userAgent = preferences.mobileModeEnabled
            ? BrowserPreferencesStore.mobileUserAgent
            : BrowserPreferencesStore.desktopUserAgent
        restoreCookiesFromDefaults()

        if let e = zb_engine_new(nil, "||example-ads.test^\n##.ad-banner") {
            zb_engine_free(e)
            NSLog("zb_adblock linked")
        }

        ContentBlocker.shared.start()

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = BrowserViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        saveCookiesToDefaults()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        saveCookiesToDefaults()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        restoreCookiesFromDefaults()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        restoreCookiesFromDefaults()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        saveCookiesToDefaults()
    }
}
