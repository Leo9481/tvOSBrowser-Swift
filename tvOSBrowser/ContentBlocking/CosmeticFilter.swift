import Foundation

/// Cosmetic filtering: the `##` rules of the ad lists, which hide what
/// network blocking leaves on a page (empty ad slots, ad boxes, overlays).
/// The rules are matched by Brave's adblock-rust (`rust/zb-adblock`).
enum CosmeticFilter {
    static let worldName = "ZBrowserCosmetic"
    static let handlerName = "zbCosmetic"

    @MainActor
    static func addScript(to webView: BrowserWebView) {
        // Players and their overlays sit in frames; each frame asks
        // for the rules of its own address.
        webView.addUserScript(script, mainFrameOnly: false, contentWorld: worldName)
    }

    /// Registers the reply-capable message handler on `webView` once.
    /// Holds only a weak reference to `webView` to avoid retain cycles.
    @MainActor
    static func registerHandler(on webView: BrowserWebView) {
        _ = webView.addMessageHandler(named: handlerName, contentWorld: worldName) { [weak webView] body, reply in
            guard let body = body as? [String: Any],
                  let webView else {
                reply(nil)
                return
            }

            let host = webView.request?.url?.host
            guard ContentBlocker.shared.settings.isOn(.ads, host: host) else {
                reply(nil)
                return
            }

            switch body["op"] as? String {
            case "page":
                guard let url = body["url"] as? String else {
                    reply(nil)
                    return
                }
                CosmeticEngine.shared.pageResources(for: url) { resources in
                    DispatchQueue.main.async {
                        reply(resources)
                    }
                }
            case "generic":
                let request: [String: Any] = [
                    "classes": body["classes"] as? [String] ?? [],
                    "ids": body["ids"] as? [String] ?? [],
                    "exceptions": body["exceptions"] as? [String] ?? [],
                ]
                CosmeticEngine.shared.genericSelectors(request) { selectors in
                    DispatchQueue.main.async {
                        reply(selectors)
                    }
                }
            default:
                reply(nil)
            }
        }
    }

    static let script = """
    (function () {
      if (window.__zbCosmetic) { return; }
      window.__zbCosmetic = true;
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
      if (!handler) { return; }
      var style = null;
      var applied = new Set();
      function hide(selectors) {
        if (!selectors || !selectors.length) { return; }
        if (!style || !style.isConnected) {
          style = document.createElement('style');
          (document.head || document.documentElement).appendChild(style);
        }
        var sheet = style.sheet;
        if (!sheet) { return; }
        selectors.forEach(function (selector) {
          if (applied.has(selector)) { return; }
          applied.add(selector);
          try { sheet.insertRule(selector + '{display:none!important}', sheet.cssRules.length); } catch (e) {}
        });
      }

      var exceptions = [];
      var seenClasses = new Set(), seenIds = new Set();
      var newClasses = [], newIds = [];
      var timer = null;
      function note(element) {
        if (element.nodeType !== 1) { return; }
        var id = element.id;
        if (id && !seenIds.has(id)) { seenIds.add(id); newIds.push(id); }
        var list = element.classList;
        if (list) {
          for (var i = 0; i < list.length; i++) {
            var name = list[i];
            if (!seenClasses.has(name)) { seenClasses.add(name); newClasses.push(name); }
          }
        }
      }
      function scan(root) {
        note(root);
        if (root.querySelectorAll) { root.querySelectorAll('[id],[class]').forEach(note); }
      }
      function flush() {
        timer = null;
        if (!newClasses.length && !newIds.length) { return; }
        var request = { op: 'generic', classes: newClasses, ids: newIds, exceptions: exceptions };
        newClasses = []; newIds = [];
        handler.postMessage(request).then(hide, function () {});
      }
      function later() { if (!timer) { timer = setTimeout(flush, 200); } }
      function watchGeneric() {
        function start() {
          scan(document.documentElement);
          flush();
          new MutationObserver(function (records) {
            records.forEach(function (record) {
              if (record.type === 'attributes') { note(record.target); return; }
              record.addedNodes.forEach(function (node) { if (node.nodeType === 1) { scan(node); } });
            });
            later();
          }).observe(document.documentElement, {
            childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'id']
          });
        }
        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', start, { once: true });
        } else {
          start();
        }
      }

      handler.postMessage({ op: 'page', url: location.href }).then(function (reply) {
        if (!reply) { return; }
        hide(reply.hide);
        if (!reply.generichide) {
          exceptions = reply.exceptions || [];
          watchGeneric();
        }
      }, function () {});
    })();
    """
}

/// The adblock-rust engine, used from one serial queue. Built in the
/// background from the ad lists each time they load; pages opened before it
/// is ready get no cosmetic filtering.
final class CosmeticEngine: @unchecked Sendable {
    static let shared = CosmeticEngine()

    private let queue = DispatchQueue(label: "com.leo9481.tvosbrowser.cosmetic", qos: .userInitiated)
    private var engine: OpaquePointer?
    private var requested = 0
    private var installed = 0

    func load(trusted: String, _ listText: String, resources: String?) {
        let generation = queue.sync { () -> Int in
            requested += 1
            return requested
        }
        DispatchQueue.global(qos: .utility).async {
            let made = trusted.withCString { trustedText in
                listText.withCString { zb_engine_new(trusted.isEmpty ? nil : trustedText, $0) }
            }
            guard let built = made else { return }
            if let resources {
                let count = resources.withCString { zb_engine_use_resources(built, $0) }
                if count < 0 { NSLog("Cosmetic engine: scriptlet resources unreadable") }
            }
            self.queue.async {
                guard generation > self.installed else {
                    zb_engine_free(built)
                    return
                }
                if let old = self.engine { zb_engine_free(old) }
                self.engine = built
                self.installed = generation
            }
        }
    }

    func scriptlets(forHost host: String) -> String? {
        queue.sync {
            guard let engine = self.engine,
                  let json = "https://\(host)/".withCString({ zb_engine_url_cosmetic(engine, $0) })
            else { return nil }
            let text = String(cString: json)
            zb_string_free(json)
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  let code = object["injected_script"] as? String,
                  !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return "(function () {\nconst scriptletGlobals = {};\n" + code + "\n})();"
        }
    }

    func pageResources(for url: String, completion: @escaping @Sendable ([String: Any]?) -> Void) {
        queue.async {
            guard let engine = self.engine,
                  let json = url.withCString({ zb_engine_url_cosmetic(engine, $0) })
            else { completion(nil); return }
            let text = String(cString: json)
            zb_string_free(json)
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
                completion(nil)
                return
            }
            completion([
                "hide": object["hide_selectors"] as? [String] ?? [],
                "exceptions": object["exceptions"] as? [String] ?? [],
                "generichide": object["generichide"] as? Bool ?? false,
            ])
        }
    }

    func genericSelectors(_ request: [String: Any], completion: @escaping @Sendable ([String]) -> Void) {
        queue.async {
            guard let engine = self.engine,
                  let data = try? JSONSerialization.data(withJSONObject: request),
                  let json = String(decoding: data, as: UTF8.self).withCString({ zb_engine_hidden_selectors(engine, $0) })
            else { completion([]); return }
            let text = String(cString: json)
            zb_string_free(json)
            completion((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String] ?? [])
        }
    }
}
