import WebKit
import Observation

@MainActor final class BrowserSession {
    let redirects = RedirectGuard()
    lazy var page = BrowserLayout.makePage(redirects: redirects)
}

/// Each pane has its own short history. Only automatic main-frame navigations
/// count. Explicit reloads, links and history traversal start a fresh attempt.
@MainActor @Observable final class RedirectGuard: WebPage.NavigationDeciding {
    private(set) var message: String?
    @ObservationIgnored private var recent: [(url: URL, time: TimeInterval)] = []

    func reset() {
        recent.removeAll(keepingCapacity: true)
        message = nil
    }

    func allows(_ url: URL, at time: TimeInterval) -> Bool {
        recent.removeAll { time - $0.time > 4 }
        if recent.filter({ $0.url == url }).count >= 5 {
            message = "网页反复跳转，已暂停加载。可刷新重试或在默认浏览器中打开。"
            return false
        }
        recent.append((url, time))
        if recent.count > 64 { recent.removeFirst() }
        message = nil
        return true
    }

    func decidePolicy(for action: WebPage.NavigationAction,
                      preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        guard action.target?.isMainFrame == true else { return .allow }
        guard action.navigationType == .other, let url = action.request.url else {
            reset()
            return .allow
        }
        return allows(url, at: ProcessInfo.processInfo.systemUptime) ? .allow : .cancel
    }
}

enum BrowserLayout {
    @MainActor static func makePage(redirects: RedirectGuard) -> WebPage {
        var configuration = WebPage.Configuration()
        #if os(macOS)
        // Keep WebKit's native platform string and identify Broski. Baidu sends
        // an HTTP downgrade script to desktop WebKit without the Safari token.
        configuration.applicationNameForUserAgent = "Broski/1.0 Safari/605.1.15"
        let controller = WKUserContentController()
        PaneChrome.installScrollbars(in: controller)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        configuration.userContentController = controller
        #endif
        return WebPage(configuration: configuration, navigationDecider: redirects)
    }

    // Measure at the site's own zoom after resizing settles. Never clip overflow:
    // very wide documents must remain readable and horizontally scrollable.
    static let script = #"""
    (() => {
        const root = document.documentElement;
        if (!(root instanceof HTMLElement) || document.contentType !== 'text/html') return;
        const original = root.style.zoom;
        let applied = false, timer;
        function fit() {
            if (applied) root.style.zoom = original;
            applied = false;
            const viewport = root.clientWidth;
            const width = document.scrollingElement?.scrollWidth || 0;
            if (viewport < 1 || width <= viewport + 2) return;
            const base = parseFloat(getComputedStyle(root).zoom) || 1;
            root.style.zoom = String(base * Math.max(0.45, (viewport - 2) / width));
            applied = true;
        }
        function schedule() {
            clearTimeout(timer);
            timer = setTimeout(fit, 140);
        }
        fit();
        document.fonts.ready.then(schedule);
        addEventListener('load', schedule, {once: true});
        let width = innerWidth;
        addEventListener('resize', () => {
            if (width === innerWidth) return;
            width = innerWidth;
            schedule();
        });
        addEventListener('pageshow', schedule);

        // Keep the gutter stable when fading the scrollbar. Native scrolling,
        // keyboard navigation and nested scroll areas remain available.
        if (!matchMedia('(prefers-contrast: more)').matches &&
            CSS.supports('scrollbar-color', 'transparent transparent')) {
            const color = root.style.scrollbarColor;
            let idle;
            const hide = () => root.style.scrollbarColor = 'transparent transparent';
            function reveal() {
                root.style.scrollbarColor = color || 'auto';
                clearTimeout(idle);
                idle = setTimeout(hide, 1100);
            }
            hide();
            addEventListener('scroll', reveal, {passive: true});
            document.addEventListener('pointermove', event => {
                if (event.clientX >= innerWidth - 24 || event.clientY >= innerHeight - 24) reveal();
            }, {passive: true});
        }
    })();
    """#
}
