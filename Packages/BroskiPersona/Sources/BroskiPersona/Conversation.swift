import Foundation
import Observation

public enum CaptionPosition: String, CaseIterable, Sendable {
    case left, bottom, right
    public var lineCount: Int { self == .bottom ? 2 : 3 }
    public static let preferenceKey = "replyCaptionPosition"
}

@MainActor @Observable
public final class Conversation {
    public struct Line: Identifiable, Equatable {
        public let id = UUID()
        public var text: String
    }

    // Keep the third line when switching to bottom so switching back is lossless.
    @ObservationIgnored var columnLimit = 66
    public private(set) var lines: [Line] = []
    public private(set) var online = false
    public private(set) var busy = false
    public private(set) var status = ""
    public private(set) var accepted: UUID?
    public private(set) var sending = false
    @ObservationIgnored private var client = ""
    @ObservationIgnored private var lastPoll = ContinuousClock.now
    @ObservationIgnored private var command: (id: UUID, text: String?, claimed: Bool, deadline: ContinuousClock.Instant)?
    @ObservationIgnored private var run = ""
    @ObservationIgnored private var partial = ""
    @ObservationIgnored private var backlog: [String] = []
    @ObservationIgnored private var advancing: Task<Void, Never>?
    @ObservationIgnored private var expiry: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var startLine = true
    @ObservationIgnored private var lastAdvance = ContinuousClock.now
    private let lifetime: Duration
    private let interval: Duration

    init(lifetime: Duration = .seconds(60), interval: Duration = .milliseconds(1650)) {
        self.lifetime = lifetime
        self.interval = interval
    }

    @discardableResult public func submit(_ text: String) -> UUID? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard value.utf8.count <= 64_000 else { status = "文字太长，请分段发送"; return nil }
        return enqueue(value)
    }

    public func interrupt() { _ = enqueue(nil) }

    private func enqueue(_ text: String?) -> UUID? {
        guard online, !sending else { return nil }
        let id = UUID()
        command = (id, text, false, .now.advanced(by: .seconds(15)))
        sending = true
        status = text == nil ? "正在中断…" : "正在发送…"
        return id
    }

    func tick(_ now: ContinuousClock.Instant = .now) {
        if online && now - lastPoll > .seconds(4) { disconnect() }
        if let command, now >= command.deadline { lostReceipt() }
    }

    private func lostReceipt() {
        status = command?.claimed == true ? "未收到确认，请先在 DSH 核对，避免重复发送" : "未发送，草稿已保留"
        command = nil
        sending = false
    }

    public func disconnect() {
        if sending { lostReceipt() } else { status = "" }
        online = false
        busy = false
        client = ""
    }

    // Only this transport response may contain a submitted prompt. The normal
    // UI snapshot is injected into the model and must never contain drafts.
    func exchange(_ data: Data) throws -> [String: Any]? {
        struct Packet: Decodable {
            let action: String
            var client, id, error, run, text: String?
            var busy, final: Bool?
        }
        let p = try JSONDecoder().decode(Packet.self, from: data)
        switch p.action {
        case "voicePoll":
            tick()
            guard let peer = p.client, !peer.isEmpty, !online || peer == client else { return [:] }
            client = peer
            lastPoll = .now
            if !online { online = true }
            if busy != (p.busy == true) { busy = p.busy == true }
            guard let next = command, !next.claimed else { return [:] }
            command?.claimed = true
            var payload: [String: Any] = ["id": next.id.uuidString, "cancel": next.text == nil]
            payload["text"] = next.text
            return ["command": payload]
        case "voiceAck":
            guard p.client == client, let next = command, next.claimed, p.id == next.id.uuidString else { return [:] }
            command = nil
            sending = false
            if let error = p.error { status = String(error.prefix(160)) }
            else if next.text == nil { status = "已请求中断" }
            else { status = "已发送到 DSH"; accepted = next.id }
            return [:]
        case "caption":
            if let key = p.run { receive(key, p.text ?? "", final: p.final == true) }
            return [:]
        default: return nil
        }
    }

    func receive(_ key: String, _ delta: String, final: Bool) {
        if key != run {
            guard !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            advancing?.cancel()
            advancing = nil
            backlog.removeAll()
            partial = ""
            startLine = true
            lastAdvance = .now - interval
            run = key
        }
        var width = partial.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
        for ch in delta {
            let weight = ch.isASCII ? 1 : 2
            if ch.isNewline || width + weight > columnLimit {
                commit()
                width = 0
                if ch.isNewline { continue }
            }
            partial.append(ch)
            width += weight
            if "。！？!?；".contains(ch) { commit(); width = 0 }
        }
        if final { commit() }
        advance()
    }

    private func commit() {
        let value = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            backlog.append(value)
            if backlog.count > 120 { backlog.removeFirst() }
        }
        partial = ""
    }

    // Revise the current line in place while tokens stream. Pace completed lines
    // arriving in a burst so intermediate sentences are actually readable.
    private func advance() {
        guard advancing == nil else { return }
        let text = (backlog.first ?? partial).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let wait = lastAdvance.advanced(by: interval) - .now
        if startLine && wait > .zero {
            advancing = Task { [weak self] in
                do { try await Task.sleep(for: wait) } catch { return }
                self?.advancing = nil
                self?.advance()
            }
            return
        }
        if startLine || lines.isEmpty {
            lines = Array(lines.suffix(2)) + [Line(text: text)]
            lastAdvance = .now
        } else { lines[lines.count - 1].text = text }
        guard let id = lines.last?.id else { return }
        for old in Array(expiry.keys) where !lines.contains(where: { $0.id == old }) {
            expiry.removeValue(forKey: old)?.cancel()
        }
        expiry[id]?.cancel()
        expiry[id] = Task { [weak self, lifetime] in
            do { try await Task.sleep(for: lifetime) } catch { return }
            self?.lines.removeAll { $0.id == id }
            self?.expiry[id] = nil
        }
        startLine = !backlog.isEmpty
        if startLine { backlog.removeFirst(); advance() }
    }
}
