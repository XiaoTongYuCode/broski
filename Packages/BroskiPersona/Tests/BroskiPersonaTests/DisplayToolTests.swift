import Foundation
import Testing
@testable import BroskiPersona

@MainActor struct DisplayToolTests {
    @Test func stateTracksManualSelectionZoomAndClose() throws {
        let w = ToolWindows()
        let first = w.openMarkdown("private body", title: "A")
        try w.performDisplay(.init(action: "open", kind: "weather", content: "上海"))
        w.move(by: -1)
        w.setZoom(2.5)
        let state = w.displayState()
        let rows = try #require(state["windows"] as? [[String: Any]])
        #expect(rows[0]["selected"] as? Bool == true)
        #expect(rows[1]["visible"] as? Bool == false)
        #expect(rows[1]["kind"] as? String == "weather")
        #expect(!String(describing: state).contains("private body"))
        w.close(first)
        #expect(throws: DisplayError.self) { try w.performDisplay(.init(action: "close", id: first)) }
        #expect(w.count == 1)
    }

    @Test func agentCanFocusDeepWindowsAndRestoreTheStack() throws {
        let windows = ToolWindows()
        let ids = (0..<10).map { windows.openMarkdown("Body", title: "Window \($0)") }
        func visibleCount() throws -> Int {
            let rows = try #require(windows.displayState()["windows"] as? [[String: Any]])
            return rows.filter { $0["visible"] as? Bool == true }.count
        }
        #expect(try visibleCount() == 10)
        try windows.performDisplay(.init(action: "focus", id: ids[4], zoom: 2.5))
        #expect(windows.selected == ids[4])
        #expect(try visibleCount() == 1)
        try windows.performDisplay(.init(action: "focus", id: ids[4], zoom: 1))
        #expect(try visibleCount() == 10)
    }

    @Test func lifetimeAndReplacement() async throws {
        let w = ToolWindows()
        w.defaultDisplaySeconds = 1
        try w.performDisplay(.init(action: "open", title: "temporary"))
        let first = try #require(w.selected)
        try w.performDisplay(.init(action: "open", title: "pinned", seconds: 0))
        let pinned = w.selected
        try w.performDisplay(.init(action: "update", id: first, content: "new", title: "updated"))
        #expect(w.selected == pinned)
        #expect(w.items[0].title == "updated")
        #expect(w.items[0].id == first)
        try w.performDisplay(.init(action: "open"))
        let third = try #require(w.selected)
        try w.performDisplay(.init(action: "lifetime", id: third, seconds: 0))
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while w.count == 3 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(w.count == 2)
        #expect(w.items.first?.id == pinned)
        #expect(w.selected == third)
        w.closeAll()
    }

    @Test func rejectsInvalidChangesBeforeMutating() throws {
        let w = ToolWindows()
        let id = w.openMarkdown("manual", title: "A")
        #expect(throws: DisplayError.self) { try w.performDisplay(.init(action: "open", seconds: -1)) }
        #expect(throws: DisplayError.self) { try w.performDisplay(.init(action: "update", id: id)) }
        #expect(throws: DisplayError.self) { try w.performDisplay(.init(action: "open", kind: "web", content: "file:///tmp")) }
        #expect(w.count == 1)
        #expect(w.current?.title == "A")
    }
}
