import Foundation
import Testing
@testable import BroskiPersona

@MainActor struct ConversationTests {
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func packet(_ fields: [String: Any], _ bridge: Conversation) throws -> [String: Any] {
        try bridge.exchange(JSONSerialization.data(withJSONObject: fields)) ?? [:]
    }

    @Test func streamingRevisesOneLineAndKeepsThreeForSidePlacement() async throws {
        let c = Conversation(interval: .milliseconds(15))
        c.receive("a", "你好", final: false)
        let first = c.lines.first?.id
        c.receive("a", "，欢迎。\n第二行\n第三行\n第四行", final: true)
        #expect(c.lines.first?.id == first)
        #expect(c.lines.first?.text == "你好，欢迎。")
        try await waitUntil { c.lines.last?.text == "第四行" }
        #expect(c.lines.map(\.text) == ["第二行", "第三行", "第四行"])
        #expect(c.lines.suffix(CaptionPosition.bottom.lineCount).map(\.text) == ["第三行", "第四行"])
    }

    @Test func idleCaptionsExpire() async throws {
        let c = Conversation(lifetime: .milliseconds(40))
        c.receive("a", "短句", final: true)
        #expect(c.lines.count == 1)
        try await waitUntil { c.lines.isEmpty }
        #expect(c.lines.isEmpty)
    }

    @Test func nextTurnDropsStaleBacklog() async throws {
        let c = Conversation(interval: .milliseconds(20))
        c.receive("a", "one\ntwo\nthree", final: true)
        c.receive("b", "new", final: true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.lines.map(\.text) == ["one", "new"])
    }

    @Test func promptIsPrivateClaimedOnceAndClearedOnlyOnMatchingAck() throws {
        let engine = PersonaEngine()
        let c = engine.conversation
        let voice = VoiceAttention(engine: engine)
        let poll = ["action": "voicePoll", "client": "web"]
        #expect(c.submit("offline") == nil)
        _ = try packet(poll, c)
        voice.transcript = "private draft"
        voice.sendDraft()
        #expect(!String(describing: engine.uiState()).contains("private draft"))
        #expect(try packet(["action": "voicePoll", "client": "other"], c).isEmpty)
        let command = try #require(try packet(poll, c)["command"] as? [String: Any])
        #expect(command["text"] as? String == "private draft")
        #expect(try packet(poll, c).isEmpty)
        let id = try #require(command["id"] as? String)
        _ = try packet(["action": "voiceAck", "client": "web", "id": "wrong"], c)
        voice.checkConversation()
        #expect(voice.transcript == "private draft")
        _ = try packet(["action": "voiceAck", "client": "web", "id": id], c)
        voice.checkConversation()
        #expect(voice.transcript.isEmpty)
        #expect(!c.sending)
    }

    @Test func disconnectPreservesUnconfirmedDraft() throws {
        let engine = PersonaEngine()
        let c = engine.conversation
        let voice = VoiceAttention(engine: engine)
        _ = try packet(["action": "voicePoll", "client": "web"], c)
        voice.transcript = "请保留"
        voice.sendDraft()
        c.tick(.now.advanced(by: .seconds(5)))
        voice.checkConversation()
        #expect(!c.online && !c.sending)
        #expect(voice.transcript == "请保留")
    }
}


#if os(macOS)
extension ConversationTests {
    @Test func captionColumnsMirrorAroundThePersona() {
        for size in [CGSize(width: 420, height: 820), CGSize(width: 1212, height: 748), CGSize(width: 2560, height: 1440)] {
            let left = CaptionLayout(size: size, bias: 0, position: .left)
            let right = CaptionLayout(size: size, bias: 0, position: .right)
            let bottom = CaptionLayout(size: size, bias: 0, position: .bottom)
            #expect(abs(left.x + right.x - size.width) < 0.01)
            #expect(left.x - left.width / 2 > 0)
            #expect(right.x - right.width / 2 > size.width / 2)
            #expect(bottom.x == size.width / 2 && bottom.y > right.y)
            #expect(CaptionPosition.left.lineCount == 3 && CaptionPosition.right.lineCount == 3)
        }
    }
}
#endif
