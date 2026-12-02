import UIKit

struct BrowserNavigationStepResult {
    let found: Bool
    let scrolled: Bool
    let atTopEdge: Bool
    let domPoint: CGPoint
    let domRect: CGRect
    let label: String
    let href: String
    let isEditable: Bool
}

struct BrowserElementActivationResult {
    let clicked: Bool
    let fieldType: String
    let href: String
    let target: String
}

struct BrowserEditableFieldMetadata {
    let title: String
    let placeholder: String
    let currentValue: String
    let hasOnSubmitForm: Bool
}

struct BrowserVideoInfo {
    let src: String
    let sources: [String]
    let poster: String
    let title: String
    let tagName: String
    let paused: Bool

    init?(dictionary: [String: Any]) {
        guard !dictionary.isEmpty else { return nil }
        self.src = dictionary["src"] as? String ?? ""
        self.sources = (dictionary["sources"] as? [String]) ?? []
        self.poster = dictionary["poster"] as? String ?? ""
        self.title = dictionary["title"] as? String ?? ""
        self.tagName = dictionary["tagName"] as? String ?? ""
        self.paused = (dictionary["paused"] as? Bool) ?? false
    }
}

@MainActor
final class BrowserDOMInteractionService {
    private static let interactiveSelector =
        "a[href], button, input:not([type='hidden']), textarea, select, option, label, summary, video[controls], [role='button'], [role='link'], [role='tab'], [role='menuitem'], [role='option'], [role='checkbox'], [role='radio'], [role='switch'], [role='combobox'], [role='searchbox'], [role='slider'], [onclick], [tabindex]:not([tabindex='-1']), [contenteditable='true'], [contenteditable='']"

    private static let editableSelector =
        "input:not([type='hidden']), textarea, select, [contenteditable='true'], [contenteditable=''], [contenteditable]"

    /// Persistent in-page spatial navigation engine injected once per document via `WKUserScript`.
    static let spatialNavigationEngineScript: String = """
    (function() {
        if (window.__tvNav && window.__tvNav.version === 2) { return; }

        var FOCUSABLE_SEL = "a[href],button,input:not([type='hidden']),textarea,select,summary,video[controls],[role='button'],[role='link'],[role='tab'],[role='menuitem'],[role='option'],[role='checkbox'],[role='radio'],[role='switch'],[role='combobox'],[role='searchbox'],[role='slider'],[onclick],[tabindex]:not([tabindex='-1']),[contenteditable='true'],[contenteditable='']";
        var EDITABLE_SEL = "input:not([type='hidden']),textarea,select,[contenteditable='true'],[contenteditable=''],[contenteditable]";

        var state = {
            version: 2,
            current: null,
            history: {}
        };

        function oppositeKey(dx, dy) {
            return (-dx) + "," + (-dy);
        }

        function dirKey(dx, dy) {
            return dx + "," + dy;
        }

        function isVisibleElement(el, cs) {
            if (!el || !el.isConnected || el.disabled) { return false; }
            if (el.getAttribute && el.getAttribute('aria-hidden') === 'true') { return false; }
            if (el.getAttribute && el.getAttribute('aria-disabled') === 'true') { return false; }
            if (!cs) { cs = getComputedStyle(el); }
            if (!cs || cs.visibility === 'hidden' || cs.display === 'none' || parseFloat(cs.opacity) <= 0.01) { return false; }
            if (cs.pointerEvents === 'none') { return false; }
            return true;
        }

        function okOverflowY(v) { return v === 'auto' || v === 'scroll' || v === 'overlay'; }
        function okOverflowX(v) { return okOverflowY(v) || v === 'hidden'; }

        function canScrollDir(el, dx, dy) {
            var cs = getComputedStyle(el);
            if (dy !== 0 && okOverflowY(cs.overflowY) && el.scrollHeight > el.clientHeight + 2) {
                if (dy > 0 && el.scrollTop + el.clientHeight < el.scrollHeight - 2) { return true; }
                if (dy < 0 && el.scrollTop > 1) { return true; }
            }
            if (dx !== 0 && okOverflowX(cs.overflowX) && el.scrollWidth > el.clientWidth + 2) {
                if (dx > 0 && el.scrollLeft + el.clientWidth < el.scrollWidth - 2) { return true; }
                if (dx < 0 && el.scrollLeft > 1) { return true; }
            }
            return false;
        }

        function findScrollContainer(el) {
            var p = el ? el.parentElement : null;
            while (p && p !== document.body && p !== document.documentElement) {
                var cs = getComputedStyle(p);
                if ((okOverflowY(cs.overflowY) && p.scrollHeight > p.clientHeight + 2) ||
                    (okOverflowX(cs.overflowX) && p.scrollWidth > p.clientWidth + 2)) {
                    return p;
                }
                p = p.parentElement;
            }
            return document.scrollingElement || document.documentElement;
        }

        function findActiveModalRoot() {
            var dialogs = document.querySelectorAll('dialog[open],[aria-modal="true"],[role="dialog"]');
            var best = null;
            var bestZ = -1;
            var vw = window.innerWidth, vh = window.innerHeight;
            for (var i = 0; i < dialogs.length; i++) {
                var d = dialogs[i];
                var cs = getComputedStyle(d);
                if (!isVisibleElement(d, cs)) { continue; }
                var r = d.getBoundingClientRect();
                if (r.width < 80 || r.height < 60) { continue; }
                if (r.right <= 0 || r.bottom <= 0 || r.left >= vw || r.top >= vh) { continue; }
                var z = parseInt(cs.zIndex, 10);
                if (!isFinite(z)) { z = d.tagName === 'DIALOG' ? 10000 : 1; }
                if (z >= bestZ) {
                    bestZ = z;
                    best = d;
                }
            }
            return best;
        }

        function measureStickyHeaderHeight() {
            var vw = window.innerWidth;
            var probes = [vw * 0.25, vw * 0.5, vw * 0.75];
            var maxH = 0;
            for (var i = 0; i < probes.length; i++) {
                var el = document.elementFromPoint(probes[i], 8);
                while (el && el !== document.body && el !== document.documentElement) {
                    var cs = getComputedStyle(el);
                    if (cs.position === 'fixed' || cs.position === 'sticky') {
                        var rc = el.getBoundingClientRect();
                        if (rc.top <= 10 && rc.height > 20 && rc.height < 220 && rc.width > vw * 0.4) {
                            maxH = Math.max(maxH, rc.bottom);
                        }
                    }
                    el = el.parentElement;
                }
            }
            return maxH;
        }

        function collectCandidates(root, offsetX, offsetY, out, seen) {
            if (!root || typeof root.querySelectorAll !== 'function') { return; }
            var vw = window.innerWidth, vh = window.innerHeight;
            var maxArea = 0.65 * vw * vh;

            var nodes = root.querySelectorAll(FOCUSABLE_SEL);
            for (var i = 0; i < nodes.length; i++) {
                var el = nodes[i];
                if (seen.has(el) || el.disabled) { continue; }
                var raw = el.getBoundingClientRect();
                if (raw.width < 6 || raw.height < 6) { continue; }
                if (raw.width * raw.height > maxArea) { continue; }
                seen.add(el);
                out.push({
                    el: el,
                    left: raw.left + offsetX,
                    top: raw.top + offsetY,
                    right: raw.right + offsetX,
                    bottom: raw.bottom + offsetY,
                    width: raw.width,
                    height: raw.height,
                    order: out.length
                });
            }

            // Traverse open Shadow DOM hosts and same-origin iframes (bounded for performance)
            var all = root.querySelectorAll('*');
            var limit = Math.min(all.length, 1500);
            for (var j = 0; j < limit; j++) {
                var node = all[j];
                if (node.shadowRoot) {
                    collectCandidates(node.shadowRoot, offsetX, offsetY, out, seen);
                } else if (node.tagName === 'IFRAME') {
                    try {
                        var fDoc = node.contentDocument;
                        if (fDoc) {
                            var fr = node.getBoundingClientRect();
                            if (fr.width > 10 && fr.height > 10) {
                                collectCandidates(fDoc, offsetX + fr.left, offsetY + fr.top, out, seen);
                            }
                        }
                    } catch (e) {}
                }
            }
        }

        function deduplicateCandidates(cands) {
            if (cands.length <= 1) { return cands; }
            var kept = [];
            for (var i = 0; i < cands.length; i++) {
                var c = cands[i];
                var dominated = false;
                for (var j = Math.max(0, kept.length - 12); j < kept.length; j++) {
                    var k = kept[j];
                    if (Math.abs(c.left - k.left) <= 4 && Math.abs(c.top - k.top) <= 4 &&
                        Math.abs(c.right - k.right) <= 4 && Math.abs(c.bottom - k.bottom) <= 4) {
                        if (k.el.contains(c.el) || c.el.contains(k.el)) {
                            dominated = true;
                            break;
                        }
                    }
                }
                if (!dominated) {
                    kept.push(c);
                }
            }
            return kept;
        }

        function isClippedByAncestor(el, rc) {
            var p = el.parentElement;
            while (p && p !== document.body && p !== document.documentElement) {
                var cs = getComputedStyle(p);
                if (cs.overflowX !== 'visible' || cs.overflowY !== 'visible') {
                    var pr = p.getBoundingClientRect();
                    if (rc.right <= pr.left + 2 || rc.left >= pr.right - 2 ||
                        rc.bottom <= pr.top + 2 || rc.top >= pr.bottom - 2) {
                        return true;
                    }
                }
                p = p.parentElement;
            }
            return false;
        }

        function isReachableInScrollArea(el, rc) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var p = el.parentElement;
            while (p && p !== document.body && p !== document.documentElement) {
                var cs = getComputedStyle(p);
                if (cs.overflowX !== 'visible' || cs.overflowY !== 'visible') {
                    var pr = p.getBoundingClientRect();
                    var rl = rc.left - pr.left + p.scrollLeft;
                    var rt = rc.top - pr.top + p.scrollTop;
                    return rl >= -4 && rt >= -4 && rl + rc.width <= p.scrollWidth + 4 && rt + rc.height <= p.scrollHeight + 4;
                }
                p = p.parentElement;
            }
            var se = document.scrollingElement || document.documentElement;
            var dl = rc.left + se.scrollLeft;
            var dt = rc.top + se.scrollTop;
            return dl >= -4 && dt >= -4 && dl + rc.width <= Math.max(se.scrollWidth, vw) + 4 && dt + rc.height <= Math.max(se.scrollHeight, vh) + 4;
        }

        function isHitVisible(el, rc) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var l = Math.max(rc.left, 0), t = Math.max(rc.top, 0);
            var r = Math.min(rc.right, vw), b = Math.min(rc.bottom, vh);
            if (r - l < 4 || b - t < 4) { return false; }
            var cx = (l + r) / 2, cy = (t + b) / 2;
            var dx = Math.min((r - l) * 0.25, 12);
            var dy = Math.min((b - t) * 0.25, 12);
            var points = [
                [cx, cy],
                [l + dx, t + dy],
                [r - dx, b - dy]
            ];
            var ownerDoc = el.ownerDocument || document;
            for (var i = 0; i < points.length; i++) {
                var hit = ownerDoc.elementFromPoint(points[i][0], points[i][1]);
                if (hit && (el === hit || el.contains(hit) || hit.contains(el))) {
                    return true;
                }
            }
            return false;
        }

        function elementLabel(el) {
            if (!el) { return ''; }
            var text = (el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) ||
                       el.innerText || el.textContent || el.placeholder || '';
            text = String(text).replace(/\\s+/g, ' ').trim();
            if (text.length > 90) { text = text.slice(0, 89) + '…'; }
            return text;
        }

        function elementHref(el) {
            if (!el) { return ''; }
            var link = (el.tagName && el.tagName.toLowerCase() === 'a') ? el : (el.closest ? el.closest('a[href]') : null);
            if (!link) { return ''; }
            var href = link.href || (link.getAttribute ? link.getAttribute('href') : '') || '';
            return String(href);
        }

        function isEditableEl(el) {
            if (!el) { return false; }
            var tag = el.tagName ? el.tagName.toLowerCase() : '';
            if (tag === 'textarea' || tag === 'select' || el.isContentEditable) { return true; }
            if (tag === 'input') {
                var t = (el.type || 'text').toLowerCase();
                return t !== 'button' && t !== 'submit' && t !== 'reset' && t !== 'checkbox' && t !== 'radio' && t !== 'hidden';
            }
            return false;
        }

        function checkAtTopEdge(x, y) {
            var se = document.scrollingElement || document.documentElement;
            if (se && se.scrollTop > 2) { return false; }
            var el = document.elementFromPoint(x, y);
            while (el && el !== document.body && el !== document.documentElement) {
                if (canScrollDir(el, 0, -1)) { return false; }
                el = el.parentElement;
            }
            return true;
        }

        function revealElement(el) {
            try { el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' }); }
            catch (e) {
                try { el.scrollIntoView({ block: 'center', inline: 'nearest' }); }
                catch (e2) { try { el.scrollIntoView(); } catch (e3) {} }
            }
            // Adjust if covered by a sticky header
            var stickyH = measureStickyHeaderHeight();
            if (stickyH > 0) {
                var rc = el.getBoundingClientRect();
                if (rc.top < stickyH + 8) {
                    window.scrollBy(0, rc.top - stickyH - 16);
                }
            }
        }

        function buildResult(el, didScroll, atTopEdge) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var rc = el.getBoundingClientRect();
            var l = Math.max(rc.left, 0), t = Math.max(rc.top, 0);
            var r = Math.min(rc.right, vw), b = Math.min(rc.bottom, vh);
            if (r <= l || b <= t) {
                l = Math.min(Math.max(rc.left, 0), vw - 2); r = l + 2;
                t = Math.min(Math.max(rc.top, 0), vh - 2); b = t + 2;
            }
            var cx = (l + r) / 2, cy = (t + b) / 2;

            var prev = state.current;
            if (prev && prev !== el && prev.isConnected) {
                try {
                    prev.dispatchEvent(new MouseEvent('mouseout', { bubbles: true, cancelable: true, view: window }));
                    prev.dispatchEvent(new MouseEvent('mouseleave', { bubbles: false, view: window }));
                } catch (e) {}
            }
            state.current = el;
            window.__navEl = el;
            try {
                ['mouseover', 'mouseenter', 'mousemove'].forEach(function(n) {
                    el.dispatchEvent(new MouseEvent(n, { bubbles: n !== 'mouseenter', cancelable: true, view: window, clientX: cx, clientY: cy }));
                });
            } catch (e) {}

            return JSON.stringify({
                found: true,
                scrolled: !!didScroll,
                atTopEdge: !!atTopEdge,
                x: cx, y: cy, l: l, t: t, r: r, b: b,
                label: elementLabel(el),
                href: elementHref(el),
                isEditable: isEditableEl(el)
            });
        }

        function scrollInDirection(x, y, dx, dy) {
            var el = document.elementFromPoint(x, y);
            while (el && el !== document.body && el !== document.documentElement) {
                if (canScrollDir(el, dx, dy)) {
                    var amt = (dy !== 0 ? el.clientHeight : el.clientWidth) * 0.65;
                    var pTop = el.scrollTop, pLeft = el.scrollLeft;
                    el.scrollTop += dy * amt;
                    el.scrollLeft += dx * amt;
                    return el.scrollTop !== pTop || el.scrollLeft !== pLeft;
                }
                el = el.parentElement;
            }
            var se = document.scrollingElement || document.documentElement;
            var bTop = se.scrollTop, bLeft = se.scrollLeft;
            var amt2 = (dy !== 0 ? window.innerHeight : window.innerWidth) * 0.65;
            window.scrollBy(dx * amt2, dy * amt2);
            return se.scrollTop !== bTop || se.scrollLeft !== bLeft;
        }

        function pickBest(x, y, dx, dy) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var cur = (state.current && state.current.isConnected) ? state.current : null;
            var O = null;
            if (cur) {
                var cr = cur.getBoundingClientRect();
                if (cr.width > 0 && cr.height > 0 &&
                    x >= cr.left - 8 && x <= cr.right + 8 && y >= cr.top - 8 && y <= cr.bottom + 8) {
                    O = cr;
                } else {
                    cur = null;
                }
            }
            if (!O) {
                O = { left: x, right: x, top: y, bottom: y, width: 0, height: 0 };
            }

            // Fast backtrack check: if user immediately reverses direction, prefer the element they came from
            var mem = state.history[dirKey(dx, dy)];
            if (cur && mem && mem.from === cur && mem.to && mem.to.isConnected) {
                var mr = mem.to.getBoundingClientRect();
                var mcs = getComputedStyle(mem.to);
                if (isVisibleElement(mem.to, mcs) && mr.width >= 6 && mr.height >= 6 &&
                    mr.left >= 0 && mr.top >= 0 && mr.right <= vw && mr.bottom <= vh &&
                    !isClippedByAncestor(mem.to, mr) && isHitVisible(mem.to, mr)) {
                    return { el: mem.to, full: true };
                }
            }

            var modalRoot = findActiveModalRoot();
            var rawCands = [];
            collectCandidates(modalRoot || document, 0, 0, rawCands, new Set());
            var cands = deduplicateCandidates(rawCands);

            var curContainer = cur ? findScrollContainer(cur) : null;
            var originCX = (O.left + O.right) / 2;
            var originCY = (O.top + O.bottom) / 2;
            var scored = [];

            for (var i = 0; i < cands.length; i++) {
                var c = cands[i];
                if (c.el === cur) { continue; }

                var cCX = (c.left + c.right) / 2;
                var cCY = (c.top + c.bottom) / 2;
                var along, perp, centerOff, overlap;

                if (dy !== 0) {
                    along = dy > 0 ? (c.top - O.bottom) : (O.top - c.bottom);
                    // Allow slight overlap for staggered grids if center is strictly in direction
                    if (along < -4) {
                        var centerDeltaY = dy > 0 ? (cCY - originCY) : (originCY - cCY);
                        if (centerDeltaY <= 8) { continue; }
                        along = Math.max(0, centerDeltaY * 0.5);
                    } else if (along < 0) {
                        along = 0;
                    }
                    perp = Math.max(0, c.left - O.right, O.left - c.right);
                    overlap = Math.max(0, Math.min(c.right, O.right) - Math.max(c.left, O.left));
                    centerOff = Math.abs(cCX - originCX);
                } else {
                    along = dx > 0 ? (c.left - O.right) : (O.left - c.right);
                    if (along < -4) {
                        var centerDeltaX = dx > 0 ? (cCX - originCX) : (originCX - cCX);
                        if (centerDeltaX <= 8) { continue; }
                        along = Math.max(0, centerDeltaX * 0.5);
                    } else if (along < 0) {
                        along = 0;
                    }
                    perp = Math.max(0, c.top - O.bottom, O.top - c.bottom);
                    overlap = Math.max(0, Math.min(c.bottom, O.bottom) - Math.max(c.top, O.top));
                    centerOff = Math.abs(cCY - originCY);
                }

                // Cone scoring: strongly reward perpendicular overlap & same container
                var score = along + perp * 3.8 + centerOff * 0.22;
                if (overlap > 4) {
                    score -= Math.min(overlap, 80) * 0.35;
                }
                if (curContainer && findScrollContainer(c.el) === curContainer) {
                    score -= 18;
                }
                // Slight penalty for offscreen items so onscreen items are always visited before scrolling
                var onScreen = c.left >= 0 && c.top >= 0 && c.right <= vw && c.bottom <= vh;
                if (!onScreen) {
                    score += 320;
                }

                scored.push({ el: c.el, rc: c, score: score, order: c.order, onScreen: onScreen });
            }

            scored.sort(function(a, b) { return (a.score - b.score) || (a.order - b.order); });

            for (var k = 0; k < scored.length; k++) {
                var item = scored[k];
                var el2 = item.el;
                var rc2 = item.rc;
                var cs2 = getComputedStyle(el2);
                if (!isVisibleElement(el2, cs2)) { continue; }

                var inside = item.onScreen && !isClippedByAncestor(el2, rc2);
                if (inside) {
                    if (!isHitVisible(el2, rc2)) { continue; }
                } else if (!isReachableInScrollArea(el2, rc2)) {
                    continue;
                }
                return { el: el2, full: inside };
            }
            return null;
        }

        state.navigate = function(x, y, dx, dy, allowScroll) {
            var prev = (state.current && state.current.isConnected) ? state.current : null;
            var atTop = checkAtTopEdge(x, y);
            var best = pickBest(x, y, dx, dy);
            if (best) {
                var didScroll = false;
                if (!best.full) {
                    revealElement(best.el);
                    didScroll = true;
                }
                if (prev && prev !== best.el) {
                    state.history[oppositeKey(dx, dy)] = { from: best.el, to: prev };
                }
                return buildResult(best.el, didScroll, checkAtTopEdge(x, y));
            }
            if (!allowScroll) {
                return JSON.stringify({ found: false, scrolled: false, atTopEdge: atTop, x: 0, y: 0, l: 0, t: 0, r: 0, b: 0, label: '', href: '', isEditable: false });
            }
            var didScrollStep = scrollInDirection(x, y, dx, dy);
            if (didScrollStep) {
                best = pickBest(x, y, dx, dy);
                if (best) {
                    if (!best.full) { revealElement(best.el); }
                    return buildResult(best.el, true, checkAtTopEdge(x, y));
                }
            }
            return JSON.stringify({ found: false, scrolled: didScrollStep, atTopEdge: checkAtTopEdge(x, y), x: 0, y: 0, l: 0, t: 0, r: 0, b: 0, label: '', href: '', isEditable: false });
        };

        state.focusInitial = function(x, y) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var modalRoot = findActiveModalRoot();
            var rawCands = [];
            collectCandidates(modalRoot || document, 0, 0, rawCands, new Set());
            var cands = deduplicateCandidates(rawCands);
            var anchorX = (x > 0 && x < vw) ? x : vw * 0.5;
            var anchorY = (y > 0 && y < vh) ? y : vh * 0.25;
            var bestEl = null;
            var bestDist = Infinity;

            for (var i = 0; i < cands.length; i++) {
                var c = cands[i];
                if (c.left < 0 || c.top < 0 || c.right > vw || c.bottom > vh) { continue; }
                if (isClippedByAncestor(c.el, c)) { continue; }
                var cs = getComputedStyle(c.el);
                if (!isVisibleElement(c.el, cs)) { continue; }
                var cx = (c.left + c.right) / 2;
                var cy = (c.top + c.bottom) / 2;
                var dist = Math.hypot(cx - anchorX, cy - anchorY);
                if (dist < bestDist && isHitVisible(c.el, c)) {
                    bestDist = dist;
                    bestEl = c.el;
                }
            }
            if (!bestEl) {
                return JSON.stringify({ found: false, scrolled: false, atTopEdge: checkAtTopEdge(anchorX, anchorY), x: 0, y: 0, l: 0, t: 0, r: 0, b: 0, label: '', href: '', isEditable: false });
            }
            return buildResult(bestEl, false, checkAtTopEdge(anchorX, anchorY));
        };

        state.currentRect = function() {
            var el = state.current;
            if (!el || !el.isConnected) {
                return JSON.stringify({ found: false, scrolled: false, atTopEdge: true, x: 0, y: 0, l: 0, t: 0, r: 0, b: 0, label: '', href: '', isEditable: false });
            }
            var cs = getComputedStyle(el);
            if (!isVisibleElement(el, cs)) {
                return JSON.stringify({ found: false, scrolled: false, atTopEdge: true, x: 0, y: 0, l: 0, t: 0, r: 0, b: 0, label: '', href: '', isEditable: false });
            }
            return buildResult(el, false, checkAtTopEdge(0, 0));
        };

        state.clear = function() {
            var prev = state.current;
            if (prev && prev.isConnected) {
                try {
                    prev.dispatchEvent(new MouseEvent('mouseout', { bubbles: true, cancelable: true, view: window }));
                    prev.dispatchEvent(new MouseEvent('mouseleave', { bubbles: false, view: window }));
                } catch (e) {}
            }
            state.current = null;
            state.history = {};
            window.__navEl = null;
            return 'ok';
        };

        window.__tvNav = state;
    })();
    """

    // MARK: - Coordinate Conversion

    func domPoint(forCursorOrigin cursorOrigin: CGPoint, in containerView: UIView, webView: BrowserWebView) async -> CGPoint {
        var point = containerView.convert(cursorOrigin, to: webView)
        if point.y < 0 {
            return point
        }
        let scale = await webView.webScale()
        guard scale > 0 else { return point }
        point.x /= scale
        point.y /= scale
        return point
    }

    // MARK: - Upgraded D-Pad Spatial Navigation

    private func ensureNavigationEngineInstalled(in webView: BrowserWebView) async {
        let installed = await webView.evaluateJavaScript("window.__tvNav && window.__tvNav.version === 2 ? '1' : '0'")
        if installed != "1" {
            await webView.evaluateJavaScript(Self.spatialNavigationEngineScript)
        }
    }

    func navigationTarget(
        fromDOMPoint point: CGPoint,
        direction: CGPoint,
        allowScroll: Bool,
        webView: BrowserWebView
    ) async -> BrowserNavigationStepResult? {
        await ensureNavigationEngineInstalled(in: webView)
        let x = Int(point.x.rounded())
        let y = Int(point.y.rounded())
        let dx = Int(direction.x.rounded())
        let dy = Int(direction.y.rounded())
        let allow = allowScroll ? "true" : "false"
        let json = await webView.evaluateJavaScript("window.__tvNav ? window.__tvNav.navigate(\(x),\(y),\(dx),\(dy),\(allow)) : ''")
        return parseNavigationResult(json)
    }

    func focusInitialElement(nearDOMPoint point: CGPoint, webView: BrowserWebView) async -> BrowserNavigationStepResult? {
        await ensureNavigationEngineInstalled(in: webView)
        let x = Int(point.x.rounded())
        let y = Int(point.y.rounded())
        let json = await webView.evaluateJavaScript("window.__tvNav ? window.__tvNav.focusInitial(\(x),\(y)) : ''")
        return parseNavigationResult(json)
    }

    func currentFocusedElementRect(in webView: BrowserWebView) async -> BrowserNavigationStepResult? {
        let json = await webView.evaluateJavaScript("window.__tvNav ? window.__tvNav.currentRect() : ''")
        return parseNavigationResult(json)
    }

    func clearNavigationFocus(in webView: BrowserWebView) async {
        await webView.evaluateJavaScript("window.__tvNav && window.__tvNav.clear();")
    }

    private func parseNavigationResult(_ json: String?) -> BrowserNavigationStepResult? {
        guard let dict = jsonDictionary(from: json) else { return nil }
        let found = (dict["found"] as? Bool) ?? false
        let scrolled = (dict["scrolled"] as? Bool) ?? false
        let atTopEdge = (dict["atTopEdge"] as? Bool) ?? false
        let x = (dict["x"] as? NSNumber)?.doubleValue ?? 0
        let y = (dict["y"] as? NSNumber)?.doubleValue ?? 0
        let l = (dict["l"] as? NSNumber)?.doubleValue ?? 0
        let t = (dict["t"] as? NSNumber)?.doubleValue ?? 0
        let r = (dict["r"] as? NSNumber)?.doubleValue ?? 0
        let b = (dict["b"] as? NSNumber)?.doubleValue ?? 0
        let label = dict["label"] as? String ?? ""
        let href = dict["href"] as? String ?? ""
        let isEditable = (dict["isEditable"] as? Bool) ?? false

        return BrowserNavigationStepResult(
            found: found,
            scrolled: scrolled,
            atTopEdge: atTopEdge,
            domPoint: CGPoint(x: x, y: y),
            domRect: CGRect(x: l, y: t, width: max(0, r - l), height: max(0, b - t)),
            label: label,
            href: href,
            isEditable: isEditable
        )
    }

    // MARK: - Push Scroll (Cursor Mode Edge Scrolling)

    func pushScroll(
        atDOMPoint point: CGPoint,
        direction: CGPoint,
        amount: CGFloat,
        zone: CGFloat,
        webView: BrowserWebView
    ) async -> Bool {
        let x = Int(point.x.rounded())
        let y = Int(point.y.rounded())
        let dx = Int(direction.x.rounded())
        let dy = Int(direction.y.rounded())
        let zoneStr = String(format: "%.2f", Double(zone))
        let amountStr = String(format: "%.2f", Double(amount))

        let script = """
        (function(){
            var x=\(x),y=\(y),dx=\(dx),dy=\(dy),zone=\(zoneStr),amount=\(amountStr);
            function okY(v){return v==="auto"||v==="scroll"||v==="overlay";}
            function okX(v){return okY(v)||v==="hidden";}
            function can(el){
                var cs=getComputedStyle(el);
                if(dy!==0&&okY(cs.overflowY)&&el.scrollHeight>el.clientHeight+1){
                    if(dy>0&&el.scrollTop+el.clientHeight<el.scrollHeight-1){return true;}
                    if(dy<0&&el.scrollTop>0){return true;}
                }
                if(dx!==0&&okX(cs.overflowX)&&el.scrollWidth>el.clientWidth+1){
                    if(dx>0&&el.scrollLeft+el.clientWidth<el.scrollWidth-1){return true;}
                    if(dx<0&&el.scrollLeft>0){return true;}
                }
                return false;
            }
            function findPanel(){
                var el=document.elementFromPoint(x,y);
                while(el&&el!==document.body&&el!==document.documentElement){
                    if(can(el)){return el;}
                    el=el.parentElement;
                }
                return null;
            }
            var panel=findPanel();
            var l=0,t=0,r=window.innerWidth,b=window.innerHeight;
            if(panel){var rc=panel.getBoundingClientRect();l=rc.left;t=rc.top;r=rc.right;b=rc.bottom;}
            var dist=dy>0?b-y:(dy<0?y-t:(dx>0?r-x:x-l));
            if(dist>zone){return "move";}
            if(panel){panel.scrollTop+=dy*amount;panel.scrollLeft+=dx*amount;return "scrolled";}
            var se=document.scrollingElement||document.documentElement;
            var bt=se.scrollTop,bl=se.scrollLeft;
            window.scrollBy(dx*amount,dy*amount);
            return (se.scrollTop!==bt||se.scrollLeft!==bl)?"scrolled":"move";
        })()
        """
        let result = await webView.evaluateJavaScript(script)
        return result == "scrolled"
    }

    // MARK: - Hover, Click & Editable Fields

    func hoverState(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> Bool {
        let body = """
        var candidate = interactiveElement || resolvedElement;
        while (candidate) {
            if (candidate.matches && candidate.matches(interactiveSelector)) { return 'true'; }
            candidate = candidate.parentElement;
        }
        return 'false';
        """
        let result = await evaluateResolvedElementJS(at: point, webView: webView, body: body)
        return result == "true"
    }

    func linkInfo(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> (href: String, target: String)? {
        let body = """
        function browserAbsoluteURL(url) {
            if (!url) { return ''; }
            try { return String(new URL(url, document.baseURI).toString()); } catch (e) { return String(url); }
        }
        var element = interactiveElement || resolvedElement;
        if (!element) { return ''; }
        var link = element.closest ? element.closest('a[href]') : null;
        if (!link && element.tagName && element.tagName.toLowerCase() === 'a') { link = element; }
        if (!link) { return ''; }
        var href = link.href || (link.getAttribute ? (link.getAttribute('href') || '') : '');
        if (!href) { return ''; }
        var target = link.getAttribute ? (link.getAttribute('target') || '') : '';
        return JSON.stringify({ href: browserAbsoluteURL(href), target: String(target || '').toLowerCase() });
        """
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: body)
        guard let dict = jsonDictionary(from: raw),
              let href = dict["href"] as? String, !href.isEmpty else {
            return nil
        }
        return (href, dict["target"] as? String ?? "")
    }

    /// Clicks either the currently highlighted D-pad navigation element (when `preferNavElement` is true)
    /// or the resolved element at `point`, and returns any detected editable field type / `_blank` link info.
    func activateElement(
        atDOMPoint point: CGPoint,
        preferNavElement: Bool,
        webView: BrowserWebView
    ) async -> BrowserElementActivationResult {
        let preferFlag = preferNavElement ? "true" : "false"
        let body = """
        function browserAbsoluteURL(url) {
            if (!url) { return ''; }
            try { return String(new URL(url, document.baseURI).toString()); } catch (e) { return String(url); }
        }
        var navEl = (\(preferFlag) && window.__tvNav && window.__tvNav.current && window.__tvNav.current.isConnected)
            ? window.__tvNav.current : null;
        var target = navEl || editableElement || interactiveElement || resolvedElement;
        if (!target) {
            return JSON.stringify({ clicked: false, fieldType: '', href: '', target: '' });
        }

        // Check for target=_blank link before clicking so caller can open a new tab
        var link = (target.tagName && target.tagName.toLowerCase() === 'a') ? target : (target.closest ? target.closest('a[href]') : null);
        var href = link ? browserAbsoluteURL(link.href || (link.getAttribute ? link.getAttribute('href') : '')) : '';
        var linkTarget = link && link.getAttribute ? String(link.getAttribute('target') || '').toLowerCase() : '';
        if (href && linkTarget === '_blank') {
            return JSON.stringify({ clicked: false, fieldType: '', href: href, target: linkTarget });
        }

        // Determine if editable
        var editableCandidate = null;
        if (target.matches && (target.matches(editableSelector) || target.matches('textarea, select'))) {
            editableCandidate = target;
        } else if (target.isContentEditable) {
            editableCandidate = target;
        } else if (editableElement) {
            editableCandidate = editableElement;
        }
        var fieldType = '';
        if (editableCandidate) {
            window.__browserLastEditableElement = editableCandidate;
            var tagName = editableCandidate.tagName ? editableCandidate.tagName.toLowerCase() : '';
            var type = (editableCandidate.type || '').toLowerCase();
            if (tagName === 'textarea' || editableCandidate.isContentEditable) { fieldType = 'text'; }
            else if (tagName === 'input' && !type) { fieldType = 'text'; }
            else { fieldType = type; }
        }

        var rc = target.getBoundingClientRect ? target.getBoundingClientRect() : null;
        var cx = rc ? (rc.left + rc.right) / 2 : x;
        var cy = rc ? (rc.top + rc.bottom) / 2 : y;
        try { if (target.focus) { target.focus(); } } catch (e) {}
        function dispatchPointerLikeEvent(type, constructorName) {
            try {
                var Ctor = window[constructorName];
                if (Ctor) {
                    var ev = new Ctor(type, { bubbles: true, cancelable: true, composed: true, view: window, clientX: cx, clientY: cy, screenX: cx, screenY: cy, button: 0, buttons: 1, pointerType: 'mouse' });
                    return target.dispatchEvent(ev);
                }
            } catch (e) {}
            var me = document.createEvent('MouseEvents');
            me.initMouseEvent(type, true, true, window, 1, cx, cy, cx, cy, false, false, false, false, 0, null);
            return target.dispatchEvent(me);
        }
        dispatchPointerLikeEvent('pointerdown', 'PointerEvent');
        dispatchPointerLikeEvent('mousedown', 'MouseEvent');
        dispatchPointerLikeEvent('pointerup', 'PointerEvent');
        dispatchPointerLikeEvent('mouseup', 'MouseEvent');
        if (typeof target.click === 'function') { target.click(); }
        else { dispatchPointerLikeEvent('click', 'MouseEvent'); }

        return JSON.stringify({ clicked: true, fieldType: fieldType, href: href, target: linkTarget });
        """
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: body)
        guard let dict = jsonDictionary(from: raw) else {
            return BrowserElementActivationResult(clicked: false, fieldType: "", href: "", target: "")
        }
        return BrowserElementActivationResult(
            clicked: (dict["clicked"] as? Bool) ?? false,
            fieldType: (dict["fieldType"] as? String ?? "").lowercased(),
            href: dict["href"] as? String ?? "",
            target: dict["target"] as? String ?? ""
        )
    }

    func editableFieldMetadata(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> BrowserEditableFieldMetadata {
        let body = """
        var target = browserEditableTarget();
        if (!target) { return JSON.stringify({ title: '', placeholder: '', value: '', hasOnSubmit: false }); }
        var title = target.title || (target.getAttribute ? target.getAttribute('aria-label') : '') || target.name || target.placeholder || '';
        var placeholder = target.placeholder || (target.getAttribute ? target.getAttribute('aria-label') : '') || '';
        var val = (typeof target.value !== 'undefined') ? String(target.value) : String(target.textContent || '');
        var hasOnSubmit = !!(target.form && (target.form.hasAttribute('onsubmit') || target.form.action));
        return JSON.stringify({ title: String(title), placeholder: String(placeholder), value: val, hasOnSubmit: hasOnSubmit });
        """
        let raw = await evaluateEditableElementJS(at: point, webView: webView, body: body)
        let dict = jsonDictionary(from: raw) ?? [:]
        return BrowserEditableFieldMetadata(
            title: dict["title"] as? String ?? "",
            placeholder: dict["placeholder"] as? String ?? "",
            currentValue: dict["value"] as? String ?? "",
            hasOnSubmitForm: (dict["hasOnSubmit"] as? Bool) ?? false
        )
    }

    func setEditableFieldValue(_ value: String, submit: Bool, atDOMPoint point: CGPoint, webView: BrowserWebView) async {
        let escaped = javaScriptEscapedString(value)
        let submitJS = submit ? "if (target.form) { if (typeof target.form.requestSubmit === 'function') { target.form.requestSubmit(); } else { target.form.submit(); } }" : ""
        let body = """
        var target = browserEditableTarget();
        if (!target) { return 'false'; }
        if (typeof target.value !== 'undefined') { target.value = '\(escaped)'; }
        else { target.textContent = '\(escaped)'; }
        if (target.dispatchEvent) {
            target.dispatchEvent(new Event('input', { bubbles: true }));
            target.dispatchEvent(new Event('change', { bubbles: true }));
        }
        \(submitJS)
        return 'true';
        """
        _ = await evaluateEditableElementJS(at: point, webView: webView, body: body)
    }

    // MARK: - Video Inspection (Async, Zero RunLoop Pumping)

    func videoInfo(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> BrowserVideoInfo? {
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: Self.videoInfoBody(directOnly: false))
        guard let dict = jsonDictionary(from: raw) else { return nil }
        return BrowserVideoInfo(dictionary: dict)
    }

    func directVideoInfo(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> BrowserVideoInfo? {
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: Self.videoInfoBody(directOnly: true))
        guard let dict = jsonDictionary(from: raw) else { return nil }
        return BrowserVideoInfo(dictionary: dict)
    }

    func isVideoActivationTarget(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> Bool {
        let body = """
        \(Self.videoHelperJS)
        if (browserLooksLikeNavigationTarget(interactiveElement) &&
            !browserContainsVideoAncestor(interactiveElement) &&
            !browserMatchesVideoIntent(interactiveElement)) {
            return 'false';
        }
        var candidate = resolvedElement;
        var depth = 0;
        while (candidate && depth < 10) {
            if (browserLooksLikeDismissControl(candidate)) { return 'false'; }
            if (candidate.tagName && candidate.tagName.toLowerCase() === 'video') { return 'true'; }
            if (browserMatchesVideoIntent(candidate)) { return 'true'; }
            candidate = candidate.parentElement;
            depth += 1;
        }
        var videos = document.querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
            if (browserVideoContainsPoint(videos[i])) {
                if (browserLooksLikeNavigationTarget(interactiveElement) && !browserContainsVideoAncestor(interactiveElement)) { return 'false'; }
                if (browserLooksLikeDismissControl(interactiveElement) || browserLooksLikeDismissControl(resolvedElement)) { return 'false'; }
                return 'true';
            }
        }
        return 'false';
        """
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: body)
        return raw == "true"
    }

    func isVideoDismissTarget(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> Bool {
        let body = """
        \(Self.videoHelperJS)
        var candidate = interactiveElement || resolvedElement;
        while (candidate) {
            if (browserLooksLikeDismissControl(candidate)) { return 'true'; }
            candidate = candidate.parentElement;
        }
        return 'false';
        """
        let raw = await evaluateResolvedElementJS(at: point, webView: webView, body: body)
        return raw == "true"
    }

    func primedVideoInfo(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> BrowserVideoInfo? {
        let body = """
        window.__browserPrimedVideoInfo = '';
        \(Self.videoResolveFunctionsJS)
        var video = browserResolveVideoElement(false);
        if (!video) { return 'no-video'; }
        try { if (video.focus) { video.focus(); } } catch (e) {}
        var finish = function() {
            try { if (video.pause) { video.pause(); } } catch (e) {}
            window.__browserPrimedVideoInfo = browserSerializeVideo(video);
        };
        try {
            var playResult = video.play ? video.play() : null;
            if (playResult && typeof playResult.then === 'function') {
                playResult.then(function() { setTimeout(finish, 0); }).catch(function() { setTimeout(finish, 0); });
            } else {
                setTimeout(finish, 0);
            }
        } catch (e) { setTimeout(finish, 0); }
        return 'started';
        """
        _ = await evaluateResolvedElementJS(at: point, webView: webView, body: body)

        let deadline = Date().addingTimeInterval(0.75)
        while Date() < deadline {
            if let result = await webView.evaluateJavaScript("window.__browserPrimedVideoInfo || ''"),
               let dict = jsonDictionary(from: result),
               let info = BrowserVideoInfo(dictionary: dict) {
                return info
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return nil
    }

    func activateVideoTarget(atDOMPoint point: CGPoint, webView: BrowserWebView, timeout: TimeInterval = 1.5) async -> BrowserVideoInfo? {
        let body = """
        \(Self.videoHelperJS)
        var target = (function() {
            var candidate = interactiveElement || resolvedElement;
            if (browserLooksLikeNavigationTarget(candidate) &&
                !browserContainsVideoAncestor(candidate) &&
                !browserMatchesVideoIntent(candidate)) { return null; }
            var depth = 0;
            while (candidate && depth < 10) {
                if (browserLooksLikeDismissControl(candidate)) { return null; }
                if (candidate.tagName && candidate.tagName.toLowerCase() === 'video') { return candidate; }
                if (browserMatchesVideoIntent(candidate)) { return candidate; }
                candidate = candidate.parentElement;
                depth += 1;
            }
            return interactiveElement || resolvedElement || null;
        })();
        if (!target) { return 'no-target'; }
        try { if (target.focus) { target.focus(); } } catch (e) {}
        if (typeof target.click === 'function') { target.click(); }
        return 'clicked';
        """
        _ = await evaluateResolvedElementJS(at: point, webView: webView, body: body)

        var lastInfo: BrowserVideoInfo?
        let deadline = Date().addingTimeInterval(max(timeout, 0.25))
        while Date() < deadline {
            if let direct = await directVideoInfo(atDOMPoint: point, webView: webView),
               !direct.src.isEmpty || !direct.sources.isEmpty {
                return direct
            }
            if let info = await videoInfo(atDOMPoint: point, webView: webView) {
                lastInfo = info
                if !info.src.isEmpty || !info.sources.isEmpty {
                    return info
                }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return lastInfo
    }

    // MARK: - Private JS Builders

    func javaScriptEscapedString(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private func evaluateResolvedElementJS(at point: CGPoint, webView: BrowserWebView, body: String) async -> String {
        let px = Int(point.x.rounded())
        let py = Int(point.y.rounded())
        let script = """
        (function(){
            var x=\(px), y=\(py);
            var interactiveSelector="\(Self.interactiveSelector)";
            var editableSelector="\(Self.editableSelector)";
            function resolveElement(root, px, py) {
                if (!root || typeof root.elementFromPoint !== 'function') { return null; }
                var element = root.elementFromPoint(px, py);
                while (element) {
                    if (element.shadowRoot && typeof element.shadowRoot.elementFromPoint === 'function') {
                        var sr = element.getBoundingClientRect();
                        var se = resolveElement(element.shadowRoot, px - sr.left, py - sr.top);
                        if (se && se !== element) { element = se; continue; }
                    }
                    if (element.tagName === 'IFRAME') {
                        try {
                            var fr = element.getBoundingClientRect();
                            var fe = resolveElement(element.contentDocument, px - fr.left, py - fr.top);
                            if (fe) { element = fe; continue; }
                        } catch (e) {}
                    }
                    return element;
                }
                return null;
            }
            function closestMatch(element, selector) {
                while (element) {
                    if (element.matches && element.matches(selector)) { return element; }
                    element = element.parentElement;
                }
                return null;
            }
            var resolvedElement = resolveElement(document, x, y);
            var interactiveElement = closestMatch(resolvedElement, interactiveSelector);
            var editableElement = closestMatch(resolvedElement, editableSelector);
            \(body)
        })()
        """
        return await webView.evaluateJavaScript(script) ?? ""
    }

    private func evaluateEditableElementJS(at point: CGPoint, webView: BrowserWebView, body: String) async -> String {
        let wrapped = """
        function browserIsEditableCandidate(el) {
            if (!el) { return false; }
            var tag = el.tagName ? el.tagName.toLowerCase() : '';
            if (el.matches && el.matches(editableSelector)) { return true; }
            return tag === 'textarea' || tag === 'select' || !!el.isContentEditable;
        }
        function browserEditableTarget() {
            var stored = window.__browserLastEditableElement;
            if (stored && stored.isConnected && browserIsEditableCandidate(stored)) { return stored; }
            var active = document.activeElement;
            if (active && browserIsEditableCandidate(active)) {
                window.__browserLastEditableElement = active;
                return active;
            }
            var candidate = editableElement || interactiveElement || resolvedElement;
            if (candidate && browserIsEditableCandidate(candidate)) {
                window.__browserLastEditableElement = candidate;
                return candidate;
            }
            if (candidate && candidate.closest) {
                var fb = candidate.closest(editableSelector) || candidate.closest('textarea, select');
                if (fb && browserIsEditableCandidate(fb)) {
                    window.__browserLastEditableElement = fb;
                    return fb;
                }
            }
            return null;
        }
        \(body)
        """
        return await evaluateResolvedElementJS(at: point, webView: webView, body: wrapped)
    }

    private func jsonDictionary(from string: String?) -> [String: Any]? {
        guard let string, !string.isEmpty, let data = string.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static let videoResolveFunctionsJS = """
    function browserAbsoluteURL(url) {
        if (!url) { return ''; }
        try { return String(new URL(url, document.baseURI).toString()); } catch (e) { return String(url); }
    }
    function browserVideoContainsPoint(video) {
        if (!video || typeof video.getBoundingClientRect !== 'function') { return false; }
        var rect = video.getBoundingClientRect();
        return x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
    }
    function browserResolveVideoElement(directOnly) {
        var candidate = resolvedElement;
        while (candidate) {
            if (candidate.tagName && candidate.tagName.toLowerCase() === 'video') { return candidate; }
            candidate = candidate.parentElement;
        }
        var videos = document.querySelectorAll('video');
        var bestVisible = null, bestArea = 0;
        for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            if (browserVideoContainsPoint(v)) { return v; }
            if (directOnly) { continue; }
            var rect = v.getBoundingClientRect();
            var w = Math.max(0, Math.min(rect.right, window.innerWidth) - Math.max(rect.left, 0));
            var h = Math.max(0, Math.min(rect.bottom, window.innerHeight) - Math.max(rect.top, 0));
            var area = w * h;
            if (area <= 0) { continue; }
            if (!v.paused && !v.ended && v.readyState >= 2) { return v; }
            if (area > bestArea) { bestArea = area; bestVisible = v; }
        }
        return directOnly ? null : bestVisible;
    }
    function browserSerializeVideo(video) {
        if (!video) { return ''; }
        var values = [];
        function add(u) {
            var abs = browserAbsoluteURL(u);
            if (abs && values.indexOf(abs) === -1) { values.push(abs); }
        }
        if (video.currentSrc) { add(video.currentSrc); }
        if (video.src) { add(video.src); }
        var sources = video.querySelectorAll('source');
        for (var i = 0; i < sources.length; i++) { add(sources[i].src || sources[i].getAttribute('src') || ''); }
        return JSON.stringify({
            src: values[0] || '',
            sources: values,
            poster: browserAbsoluteURL(video.poster || ''),
            title: video.getAttribute('title') || video.getAttribute('aria-label') || document.title || '',
            tagName: video.tagName ? video.tagName.toLowerCase() : '',
            paused: !!video.paused
        });
    }
    """

    private static func videoInfoBody(directOnly: Bool) -> String {
        """
        \(videoResolveFunctionsJS)
        var video = browserResolveVideoElement(\(directOnly ? "true" : "false"));
        return browserSerializeVideo(video);
        """
    }

    private static let videoHelperJS = """
    function browserVideoContainsPoint(video) {
        if (!video || typeof video.getBoundingClientRect !== 'function') { return false; }
        var rect = video.getBoundingClientRect();
        return x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
    }
    function browserLooksLikeDismissControl(el) {
        if (!el) { return false; }
        var tag = el.tagName ? el.tagName.toLowerCase() : '';
        var role = el.getAttribute ? (el.getAttribute('role') || '').toLowerCase() : '';
        var isBtn = tag === 'button' || tag === 'a' || role === 'button' || typeof el.onclick === 'function' || (typeof el.tabIndex === 'number' && el.tabIndex >= 0);
        if (!isBtn) { return false; }
        var text = (el.textContent || '').replace(/\\s+/g, ' ').trim();
        var shortText = text.length <= 3 ? text : '';
        var label = [el.id || '', el.className || '', el.getAttribute ? (el.getAttribute('aria-label') || '') : '', el.getAttribute ? (el.getAttribute('title') || '') : '', el.getAttribute ? (el.getAttribute('name') || '') : '', shortText].join(' ').toLowerCase();
        if (!label) { return false; }
        if ((/(^|[^a-z])(close|dismiss|cancel|collapse|minimi[sz]e|exit)([^a-z]|$)/).test(label) || label.indexOf('modal-close') !== -1 || label.indexOf('icon-close') !== -1) { return true; }
        return shortText === '×' || shortText === '✕' || shortText === '✖' || shortText === 'x' || shortText === 'X';
    }
    function browserMatchesVideoIntent(el) {
        if (!el || browserLooksLikeDismissControl(el)) { return false; }
        var value = [el.id || '', el.className || '', el.getAttribute ? (el.getAttribute('role') || '') : '', el.getAttribute ? (el.getAttribute('aria-label') || '') : '', el.getAttribute ? (el.getAttribute('title') || '') : ''].join(' ').toLowerCase();
        if (!value) { return false; }
        return (/(^|[^a-z])(play|watch|resume|trailer)([^a-z]|$)/).test(value) || value.indexOf('ytp-') !== -1 || value.indexOf('video-play') !== -1 || value.indexOf('play-button') !== -1;
    }
    function browserContainsVideoAncestor(el) {
        var c = el, d = 0;
        while (c && d < 10) {
            if (c.tagName && c.tagName.toLowerCase() === 'video') { return true; }
            c = c.parentElement; d += 1;
        }
        return false;
    }
    function browserLooksLikeNavigationTarget(el) {
        if (!el) { return false; }
        var tag = el.tagName ? el.tagName.toLowerCase() : '';
        if (tag !== 'a' && tag !== 'button') { return false; }
        if (el.closest && el.closest('nav, header, [role="navigation"]')) { return true; }
        if (tag === 'a') {
            var href = (el.getAttribute ? (el.getAttribute('href') || '') : '').trim().toLowerCase();
            if (href && href !== '#' && href.indexOf('javascript:') !== 0 && href.indexOf('mailto:') !== 0 && href.indexOf('tel:') !== 0) { return true; }
        }
        return false;
    }
    """
}
