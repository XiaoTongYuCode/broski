#if os(macOS)
import Foundation
import Testing
@testable import BroskiPersona

@MainActor struct ToolPreviewTests {
    @Test func widthGateAndFocus() throws {
        let w = ToolWindows()
        let id = w.openMarkdown("kept", title: "Original")
        w.setZoom(1.6)
        let p = w.previews
        let card = ToolPreview(kind: .read, title: "file", text: "line")
        for size in [CGSize(width: 899,height: 500), CGSize(width: 1000,height: 1100)] {
            p.resize(size)
            p.enqueue(card)
            #expect(p.slots.compactMap { $0 }.isEmpty)
        }
        p.resize(CGSize(width: 900,height: 620))
        p.enqueue(card)
        #expect(p.slots[0]?.id == card.id)
        #expect(w.selected == id && w.count == 1 && w.current?.zoom == 1.6)
        p.resize(CGSize(width: 700,height: 620))
        #expect(p.slots[0] == nil)
        p.resize(CGSize(width: 1100,height: 620))
        #expect(p.slots[0] == nil)
        p.enabled = false
        p.enqueue(card)
        #expect(p.slots[0] == nil)
    }

    @Test func queueAdvancesAndLateCallbacksAreHarmless() async throws {
        let p = ToolPreviews()
        p.resize(CGSize(width: 1200,height: 700))
        let cards = (1...3).map { ToolPreview(kind: .web, title: String($0), url: URL(string:"https://example.org/\($0)")) }
        for card in cards { p.enqueue(card) }
        #expect(p.slots.compactMap { $0?.title } == ["1","2"])
        p.ready(cards[0].id)
        try await Task.sleep(for: .milliseconds(450))
        #expect(p.slots[0]?.title == "1")
        p.ready(cards[0].id)
        let limit = ContinuousClock.now.advanced(by: .seconds(3))
        while p.slots[0]?.title == "1" && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(40)) }
        #expect(p.slots.compactMap { $0?.title } == ["3","2"])
        p.enabled = false
        p.ready(cards[1].id)
        #expect(p.slots.compactMap { $0 }.isEmpty)
    }
}
#endif
