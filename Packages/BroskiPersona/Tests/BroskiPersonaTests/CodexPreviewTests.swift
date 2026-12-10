#if os(macOS)
import Foundation
import Testing
@testable import BroskiPersona

@MainActor struct CodexPreviewTests {
    private let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="

    @Test func optInAndMinimumVisibility() async throws {
        let preview = CodexPreview()
        func send(_ phase: String, _ surface: String) throws {
            _ = try preview.exchange(JSONSerialization.data(withJSONObject: [
                "phase": phase, "surface": surface, "id": "a", "session": "s", "image": png
            ]))
        }
        try send("begin", "browser")
        try send("end", "browser")
        #expect(preview.browser.frame == nil)
        preview.screenshots = true
        try send("end", "browser")
        #expect(preview.browser.frame == nil)
        try send("begin", "browser")
        try send("end", "computer") // Post hook may lack the original REPL input.
        try #require(preview.browser.frame != nil)
        preview.browser.appeared()
        try await Task.sleep(for: .milliseconds(900))
        #expect(preview.browser.frame != nil)
        for _ in 0..<40 where preview.browser.frame != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(preview.browser.frame == nil)
    }

    @Test func overlappingSessionsAndDisconnect() async throws {
        let preview = CodexPreview()
        preview.screenshots = true
        let a = CodexSlot.Call(session: "one", id: "same")
        let b = CodexSlot.Call(session: "two", id: "same")
        preview.computer.begin(a)
        preview.computer.begin(b)
        preview.browser.begin(b)
        preview.computer.finish(session: "one")
        #expect(!preview.computer.contains(a))
        #expect(preview.computer.contains(b))
        #expect(preview.browser.contains(b))
        preview.disconnect()
        #expect(!preview.screenshots)
        #expect(!preview.computer.contains(b))
        #expect(!preview.browser.contains(b))
    }
}
#endif
