#if os(macOS)
import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI
import WebKit
import Testing
@testable import BroskiPersona

// Opt in on a logged-in Mac. Only the local WebKit window owned by this test is shared.
@MainActor struct CodexLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BROSKI_TEST_CAPTURE"] == "1"))
    func changingWindow() async throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 50, y: 50, width: 480, height: 290)
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Broski · 测试网页"
        let page = WKWebView(frame: rect)
        window.contentView = page
        page.loadHTMLString("""
        <style>body{margin:32px;color:white;background:#a93625;font:18px system-ui}
        button{font:inherit;padding:8px 18px;border-radius:12px;border:none}</style>
        <h2>上海漫步</h2><p id="route">第一站 · 外滩</p>
        <button onclick="document.body.style.background='#16438c';
            document.querySelector('#route').textContent='第二站 · 苏州河'">下一站</button>
        """, baseURL: nil)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(350))
        let content = try await SCShareableContent.currentProcess
        let target = try #require(content.windows.first { $0.windowID == window.windowNumber })
        let preview = CodexPreview()
        let slot = preview.browser
        defer { preview.disconnect() }
        slot.select(SCContentFilter(desktopIndependentWindow: target))
        let stage = NSWindow(contentRect: rect.offsetBy(dx: 510, dy: 0), styleMask: [.titled], backing: .buffered, defer: false)
        stage.contentView = NSHostingView(rootView: CodexPreviewStage(preview: preview))
        stage.orderFrontRegardless()
        defer { stage.orderOut(nil) }
        let call = CodexSlot.Call(session: "test", id: "live")
        slot.begin(call)
        func waitForColor(red: Bool) async throws {
            for _ in 0..<60 {
                if let image = slot.frame {
                    let bitmap = NSBitmapImageRep(cgImage: image)
                    if let c = bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.deviceRGB),
                       red ? c.redComponent > c.blueComponent : c.blueComponent > c.redComponent { return }
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            Issue.record("Missing live color change. \(slot.error ?? "No stream error")")
        }
        try await waitForColor(red: true)
        _ = try await page.evaluateJavaScript("document.querySelector('button').click()")
        try await waitForColor(red: false)
        #expect(slot.live)
        let snapshot = try await page.takeSnapshot(configuration: nil)
        let image = try #require(snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil))
        slot.end(call, image: image)
        #expect(!slot.isStreaming)
        #expect(preview.heading(.browser).contains("工具截图"))
        try await Task.sleep(for: .milliseconds(850))
        #expect(slot.frame != nil)
        try await Task.sleep(for: .milliseconds(650))
        #expect(slot.frame == nil)
    }
}
#endif
