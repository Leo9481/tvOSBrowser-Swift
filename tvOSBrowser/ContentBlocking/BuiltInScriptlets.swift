import Foundation

/// Small page scripts of our own, applied wherever Ads blocking is on, for ad
/// engines that arrive as code written into the page itself: no address to
/// block, so the lists can't reach them.
enum BuiltInScriptlets {
    @MainActor
    static func addScript(to webView: BrowserWebView) {
        // Ad engines run in players' frames too; must run in the page's own world.
        webView.addUserScript(source, mainFrameOnly: false, contentWorld: nil)
    }

    /// Adcash's engine keeps itself in `window.aclib` and shows popunders and
    /// in-page notifications through it. Defining it non-configurable and
    /// throwing on read stops it before it shows anything.
    static let source = """
    (function () {
      try {
        var existing = Object.getOwnPropertyDescriptor(window, 'aclib');
        if (existing && !existing.configurable) { return; }
        Object.defineProperty(window, 'aclib', {
          configurable: false,
          get: function () { throw new ReferenceError('aclib is not defined'); },
          set: function () {}
        });
      } catch (e) {}
    })();
    """
}
