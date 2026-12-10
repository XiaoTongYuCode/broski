import Testing
import WebKit
@testable import BroskiPersona

@MainActor
struct BrowserLayoutTests {
    @Test func automaticRedirectsAreBoundedPerWindow() {
        let guardA = RedirectGuard()
        let guardB = RedirectGuard()
        let url = URL(string: "https://example.org/")!
        for i in 0..<5 {
            #expect(guardA.allows(url, at: Double(i) / 10))
        }
        #expect(!guardA.allows(url, at: 0.6))
        #expect(guardA.message != nil)
        #expect(guardB.allows(url, at: 0.6))
        guardA.reset()
        #expect(guardA.allows(url, at: 0.7))
        #expect(guardA.message == nil)
        #expect(guardA.allows(url, at: 6))
    }

    @Test func readingRateRecoversForInteraction() {
        let engine = PersonaEngine()
        engine.windows.openMarkdown("Read", title: "Test")
        #expect(engine.renderFPS == 120)
        for _ in 0..<150 { engine.step(1.0 / 60) }
        #expect(engine.renderFPS == 30)
        engine.perform(.smile)
        #expect(engine.renderFPS == 120)
    }

    @Test func multipleWindowsThrottleOnlyWhileIdle() {
        let engine = PersonaEngine()
        engine.windows.openMarkdown("A", title: "First")
        engine.windows.openMarkdown("B", title: "Second")
        for _ in 0..<150 { engine.step(1.0 / 60) }
        #expect(engine.renderFPS == 20)
        engine.setSleeping(true)
        for _ in 0..<60 { engine.step(0.05) }
        #expect(engine.renderFPS == 10)
        engine.interact()
        #expect(engine.renderFPS == 120)
    }

    #if os(macOS)
    @Test func fixedWidthFitsAndRecoversAfterResizing() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(
            source: BrowserLayout.script, injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1050, height: 640), configuration: config)
        view.loadHTMLString("<!doctype html><body style='margin:0;min-width:1250px;height:1500px'>Test</body>", baseURL: nil)
        for width: CGFloat in [1050, 714, 1500, 1050] {
            view.setFrameSize(CGSize(width: width, height: 640))
            var fits = false
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(50))
                let result = try await view.evaluateJavaScript("""
                    location.protocol === 'about:' && document.body?.textContent === 'Test' &&
                    document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1 &&
                    // WebKit reports body layout width before root CSS zoom. Compare
                    // its rendered width with the viewport inside the scrollbar.
                    Math.abs(innerWidth - \(width)) <= 1 &&
                    Math.abs(document.body.offsetWidth * (parseFloat(getComputedStyle(document.documentElement).zoom) || 1)
                        - document.documentElement.clientWidth) <= 3 &&
                    (innerWidth < 1250 || !document.documentElement.style.zoom)
                    """)
                if result as? Bool == true { fits = true; break }
            }
            #expect(fits, "Width \(width)")
        }
    }
    #endif
}
