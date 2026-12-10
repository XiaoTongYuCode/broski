import WebKit

enum BrowserLayout {
    @MainActor static func makePage() -> WebPage {
        var configuration = WebPage.Configuration()
        #if os(macOS)
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        configuration.userContentController = controller
        #endif
        return WebPage(configuration: configuration)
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
