import Testing
import WebKit

@testable import BroskiPersona

@MainActor
struct DisplayTests {
    @Test func formatsAndCoordinates() throws {
        for (name, kind) in [
            ("a.HTML", DisplayKind.html), ("a.md", .markdown), ("x.py", .code), ("a.csv", .table),
            ("x.ipynb", .json), ("x.gpx", .geo), ("a.ics", .records),
        ] {
            #expect(DisplayKind.file(URL(fileURLWithPath: name)) == kind)
        }
        #expect(DisplayKind.file(URL(fileURLWithPath: "x.pdf")) == nil)
        #expect(Point.parse("31.2， 121.4") == Point(31.2, 121.4))
        #expect(Point.parse("91,0") == nil)
        #expect(Point.parse("nan,0") == nil)
        let g = try Geography.read(
            #"{"type":"Feature","properties":{"name":"Park"},"geometry":{"type":"Point","coordinates":[121,31]}}"#)
        #expect(g.pins.first == Point(31, 121, "Park"))
        let track = try Geography.read(
            #"<gpx><trkseg><trkpt lat="31" lon="121"/><trkpt lat="32" lon="120"/></trkseg></gpx>"#)
        #expect(track.paths.first?.count == 2)
        let kml = try Geography.read("<kml><coordinates>121,31,0 120,32,0</coordinates></kml>")
        #expect(kml.paths == track.paths)
        #expect(UtilityPane.makeQR("上海") != nil)
        #expect(UtilityPane.makeQR(String(repeating: "x", count: 2500)) == nil)
    }

    #if os(macOS)
    @Test func scrollingStaysLocalAndClearsItsIndicator() async throws {
        let config = WKWebViewConfiguration()
        PaneChrome.installScrollbars(in: config.userContentController)
        let views = (0..<2).map { _ in
            WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 360), configuration: config)
        }
        let html = try PreviewDocument.render(.text, String(repeating: "Line\n", count: 200), "", false)
        for view in views { view.loadHTMLString(html, baseURL: nil) }
        for view in views {
            for _ in 0..<60 {
                if (try? await view.evaluateJavaScript("document.querySelector('main')?.scrollHeight > 360")) as? Bool == true { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            let inset = try await view.evaluateJavaScript("document.querySelector('main').getBoundingClientRect().top") as? Double
            #expect(inset == Double(PaneChrome.height))
        }
        _ = try await views[0].evaluateJavaScript("window.scrollTo(0,180)")
        let check = "document.documentElement.hasAttribute('data-broski-scrolling')"
        var appeared = false
        for _ in 0..<30 {
            if try await views[0].evaluateJavaScript(check) as? Bool == true { appeared = true; break }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(appeared)
        let other = try await views[1].evaluateJavaScript("scrollY === 0 && !" + check) as? Bool
        #expect(other == true)
        try await Task.sleep(for: .milliseconds(1100))
        let settled = try await views[0].evaluateJavaScript("scrollY > 0 && !" + check) as? Bool
        #expect(settled == true)
    }
    #endif

    @Test func isolatedHTML() async throws {
        for enabled in [false, true] {
            let config = WKWebViewConfiguration()
            let probe = FrameProbe()
            let controller = config.userContentController
            controller.add(probe, contentWorld: .defaultClient, name: "probe")
            controller.addUserScript(
                WKUserScript(
                    source:
                        "if (window !== top) webkit.messageHandlers.probe.postMessage(document.body.innerText)",
                    injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
            let html = "<body>static<script>document.body.textContent='interactive'</script></body>"
            view.loadHTMLString(try PreviewDocument.render(.html, html, "", enabled), baseURL: nil)
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(60))
                // WebKit can report the initial empty frame before the fixture loads.
                if let text = probe.text, !text.isEmpty { break }
            }
            let expected = enabled ? "interactive" : "static"
            #expect(probe.text == expected, "HTML frame got \(probe.text ?? "nothing")")
        }
    }

    @Test func localRendering() async throws {
        let cases: [(DisplayKind, String, String, String)] = [
            (.code, "let x = 42", "swift", "!!document.querySelector('.hljs-keyword')"),
            (
                .markdown, "# 上海\n\n$x^2$\n\n|a|b|\n|---|---|\n|1|2|\n\n<script>window.bad=true</script>", "",
                "!!document.querySelector('h1') && !!document.querySelector('table') && !!document.querySelector('.katex') && !window.bad"
            ),
            (.math, #"\sqrt{x}"#, "", "!!document.querySelector('.katex')"),
            (.diagram, "flowchart LR\n A --> B", "", "document.querySelector('img')?.naturalWidth > 0"),
            (
                .svg, "<svg xmlns='http://www.w3.org/2000/svg' width='42' height='42'/>", "",
                "document.querySelector('img')?.complete && document.querySelector('img').naturalWidth > 0"
            ),
            (
                .table, "city,n\nShanghai,3\nLondon,4", "",
                "document.querySelectorAll('tbody tr').length===2 && document.querySelectorAll('option').length===2"
            ),
            (.json, "{\"city\":\"上海\"}", "", "!!document.querySelector('details .leaf')"),
            (.records, "FN:Lin", "", "document.querySelector('h2')?.textContent.includes('Lin')"),
            (
                .text, "</script><script>window.bad=true</script>", "",
                "document.querySelector('main')?.textContent.includes('</script>') && !window.bad"
            ),
        ]
        for (kind, text, lang, check) in cases {
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 500))
            view.loadHTMLString(try PreviewDocument.render(kind, text, lang, false), baseURL: nil)
            var ok = false
            for _ in 0..<60 {
                try await Task.sleep(for: .milliseconds(80))
                if (try? await view.evaluateJavaScript(check)) as? Bool == true {
                    ok = true
                    break
                }
            }
            let detail = try? await view.evaluateJavaScript(
                "[document.querySelector('main')?.innerText.slice(0,150),document.querySelector('img')?.naturalWidth,document.querySelector('img')?.complete].join('|')"
            )
            #expect(ok, "\(kind.rawValue) \(String(describing:detail))")
        }
    }
}

@MainActor private final class FrameProbe: NSObject, WKScriptMessageHandler {
    var text: String?
    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        text = message.body as? String
    }
}
