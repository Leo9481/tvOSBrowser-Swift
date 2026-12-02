# tvOSBrowser-Swift

A modern Swift port of [tvOSBrowser](https://github.com/Leo9481/tvOSBrowser) for Apple TV (tvOS 16+), featuring Swift `async/await` JavaScript evaluation, a minimal Objective-C runtime shim for private WebKit/AVKit APIs, a significantly upgraded D-pad spatial navigation engine, and GitHub Actions macOS CI verification.

> **Disclaimer:** This project dynamically loads private WebKit APIs at runtime on tvOS. It is intended for personal sideloading via Xcode and cannot be distributed on the App Store.

## Key Improvements over the Objective-C Original

- **Pure Swift Architecture (`@MainActor` + `async/await`)**: All view controllers, coordinators, services, models, and native video playback are written in Swift.
- **Minimal Obj-C Runtime Shim (`tvOSBrowser/Runtime/`)**: Reduced from ~2,500 lines of Objective-C runtime/experimental hacks to two focused files:
  - `BrowserWebKitRuntimeShim`: Dynamically loads `WebKit.framework`, instantiates `WKWebView`, configures media preferences, exposes KVO `estimatedProgress`, and provides completion-based JS/cookie/website-data bridges + the `WebCoreNSURLSessionTaskTransactionMetrics` privacy stance crash fix.
  - `BrowserApplicationEventShim`: Lightweight `UIApplication.sendEvent:` swizzle for native video player remote scrubbing/skipping and guaranteed global D-pad/Select release notifications.
- **Zero Main-Thread RunLoop Pumping**: Replaced every synchronous `BrowserPumpRunLoopUntil` / `NSRunLoop.run(mode:before:)` call with true `async/await` continuations and `Task.sleep`, eliminating re-entrancy glitches and UI stalls.
- **Significantly Upgraded D-Pad Navigation Mode**:
  - Persistent in-page spatial navigation engine (`window.__tvNav`) injected once via `WKUserScript` instead of re-parsing JS on every press.
  - Recursive **Shadow DOM** and **same-origin `iframe`** traversal.
  - **Modal/dialog focus trapping** (`<dialog open>`, `[aria-modal="true"]`, `[role="dialog"]`).
  - **Cone-based spatial scoring** with perpendicular overlap bonuses, same-scroll-container affinity, and **backtrack history memory** so reversing direction returns cleanly to the previous element.
  - **Multi-point occlusion checks** and **sticky-header-aware** scrolling.
  - **Smart top-bar handoff**: Pressing Up scrolls up first when scrolled down, and hands off to the top bar when at the top edge.
  - **Auto-focus** on page load and mode switches, **direct element activation** (no stale coordinate misses), **adaptive spring-animated focus ring**, and a **Safari-style bottom-left link/element preview pill**.
  - Smooth **hold-to-repeat acceleration** and floating **mode indicator toasts**.
- **Z-Browser Ad & Tracker Blocker**:
  - Network blocking via WebKit `WKContentRuleListStore` (EasyList, EasyPrivacy, uBlock Origin lists, Peter Lowe's list, and HaGeZi Light) with automatic daily updates stored in tvOS `Caches`.
  - Cosmetic filtering (`##` selectors) and uBlock Origin scriptlets (`1.77.4`) powered by Brave's `adblock-rust` (`0.13.6`) compiled for tvOS (`aarch64-apple-tvos` + universal Simulator).
  - Built-in Adcash scriptlet, DuckDuckGo `autoconsent` cookie-banner dismissal, and list-based + no-press popup/redirect blocking.
  - Side Menu controls for Block Ads, Block Trackers, Hide Cookie Banners, per-site toggle, manual filter-list updates, and Content Blocking Diagnostics. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- **Performance & Usability**:
  - Cached `window.innerWidth` web-scale factor instead of querying JS on every hover/scroll frame.
  - Throttled and coalesced async hover checks in Cursor Mode for smooth 60fps pointer movement.
  - Downscaled `UIGraphicsImageRenderer` tab thumbnails (up to 8 tabs).
  - Top bar loading progress bar, Back/Forward availability dimming, tab count badge, and smart URL/Google Search input pre-filled with the current URL.

## Controls

- **D-Pad Navigation (default)**: Use arrow buttons to jump between links, buttons, and inputs. Press **Select** to activate the highlighted item. Press **Up** at the top of a page to focus the top bar.
- **Hold Play/Pause**: Toggle between **D-Pad Navigation** and **Cursor Mode**.
- **Cursor Mode**: Move the pointer with the touch surface or D-pad (hold to accelerate or edge-scroll) and press **Select** to click.
- **Menu**: Go back (or prompt to exit on the root page).
- **Double-press Play/Pause**: Open the Side Menu (Favorites, History, Tabs, Font Size, Page Scaling, Full Screen Player, User Agent, Media Diagnostics, Cache/Cookie clearing).

## Building

1. Open `tvOSBrowser.xcodeproj` in Xcode (16+).
2. Select your Apple TV (or Apple TV Simulator) and set your signing team if deploying to a physical device.
3. Build and run (`⌘R`).
