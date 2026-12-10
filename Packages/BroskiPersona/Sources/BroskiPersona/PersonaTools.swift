import Foundation
import SwiftUI

private struct UICommand: Decodable {
    let action: String
    var gesture: String?
    var x, y, duration: Double?
    var seconds, count: Int?
    var theme, style, run, phase, tool, color: String?
    var thinking: Bool?
    var calls: [String: String]?
    var leftEye, rightEye, smile, glow, glowWidth, shading, perspective, size, minimumStay: Double?
}

extension PersonaEngine {
    func uiState() -> [String: Any] {
        checkIdle()
        var state = windows.displayState()
        #if os(macOS)
        state["toolPreviews"] = windows.previews.summary
        #endif
        var persona: [String: Any] = [
            "asleep": isAsleep, "autoSleepSeconds": autoSleepSeconds, "microphoneActive": listening,
            "attention": attention.rawValue, "activeTools": activeCalls.count, "busyTurns": remoteRuns.count,
            "theme": appearance.isEmpty ? "system" : appearance,
            "reaction": currentReaction,
            "leftEye": tuning.lEyeBlink, "rightEye": tuning.rEyeBlink, "smile": tuning.smileEyes,
            "glow": tuning.glow, "glowWidth": tuning.glowWidth, "shading": tuning.shading,
            "perspective": tuning.perspective, "size": tuning.headSize, "minimumStay": tuning.minimumToolStay,
            "style": tuning.toolStyle.rawValue.lowercased()
        ]
        if let directedLook, .now < directedLook.until {
            persona["attention"] = "directed"
            persona["gaze"] = [directedLook.point.x, directedLook.point.y]
        }
        state["persona"] = persona
        return state
    }

    func handleUI(_ data: Data) throws {
        let c = try JSONDecoder().decode(UICommand.self, from: data)
        switch c.action {
        #if os(macOS)
        case "preview":
            struct Packet: Decodable { let card: ToolPreview }
            windows.previews.enqueue(try JSONDecoder().decode(Packet.self, from: data).card)
        #endif
        case "reaction": try react(c.gesture ?? "")
        case "gaze":
            let duration = c.duration ?? 2
            guard (0...60).contains(duration), let x = c.x, let y = c.y,
                  (-1...1).contains(x), (-1...1).contains(y) else { throw DisplayError("Use x,y in -1...1 and duration in 0...60") }
            interact()
            directedLook = duration == 0 ? nil : (SIMD2(x,y), .now.advanced(by: .seconds(duration)))
        case "idle":
            guard let seconds = c.seconds, (0...86400).contains(seconds) else { throw DisplayError("Use 0...86400 seconds") }
            autoSleepSeconds = seconds
        case "tune": try configure(c)
        case "reset":
            tuning = PersonaTuning()
            toolAppearance.removeAll()
            directedLook = nil
            interact()
        case "demo":
            guard let count = c.count, [1,3,9].contains(count) else { throw DisplayError("Choose 1, 3 or 9 icons") }
            showToolDemo(count: count)
        case "run":
            guard let key = c.run else { throw DisplayError("Missing run ID") }
            if c.phase == "end" { finishRemoteRun(key); return }
            if c.phase == "start" { interact() }
            if let thinking = c.thinking ?? (c.phase == "start" ? true : nil) {
                if thinking { thinkingRuns.insert(key) } else { thinkingRuns.remove(key) }
            }
            if c.phase == "toolError" { toolFailed() }
            remoteRuns[key] = .now.advanced(by: .seconds(45))
            let calls = c.calls ?? [:]
            var icons = remoteIcons[key] ?? [:]
            for id in Array(icons.keys) where calls[id] == nil {
                if let handle = icons.removeValue(forKey: id) { endTool(handle) }
            }
            for (id, name) in calls where icons[id] == nil {
                let symbol = name.contains("search") ? "magnifyingglass" : name.contains("read") ? "doc" : name.contains("bash") ? "terminal" : "wrench.and.screwdriver"
                icons[id] = beginTool(name, icon: Image(systemName: symbol))
            }
            remoteIcons[key] = icons
        default:
            try windows.performDisplay(JSONDecoder().decode(DisplayCommand.self, from: data))
            if c.action != "state" { interact() }
        }
    }

    public func showToolDemo(count: Int) {
        guard [1,3,9].contains(count) else { return }
        for i in 0..<count {
            let example = [("Search","magnifyingglass"),("Files","folder"),("Calendar","calendar")][i % 3]
            let id = beginTool(example.0, icon: Image(systemName: example.1))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(count == 1 ? 0.45 : 3.6 + Double(count-1-i) * 0.75))
                self?.endTool(id)
            }
        }
    }

    func finishRemoteRun(_ key: String) {
        thinkingRuns.remove(key)
        if let icons = remoteIcons.removeValue(forKey: key) {
            for id in icons.values { endTool(id) }
        }
        if remoteRuns.removeValue(forKey: key) != nil { lastInteraction = .now }
    }

    private func react(_ value: String) throws {
        let moods: [String: [PersonaGesture]] = [
            "happy": [.smile,.nod], "curious": [.tilt,.listen], "confused": [.tilt,.squint],
            "agree": [.nod,.smile], "disagree": [.shake], "playful": [.winkRight,.smile],
            "focused": [.think,.squint], "amazed": [.surprised,.doubleBlink]
        ]
        let names = value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...8).contains(names.count), names.allSatisfy({ $0 == "wake" || moods[$0] != nil || PersonaGesture(rawValue: $0) != nil }) else {
            throw DisplayError("Use up to eight supported gesture or emotion names")
        }
        reactionTask?.cancel()
        func play(_ name: String, on engine: PersonaEngine) -> Double {
            if name == "sleep" || name == "wake" {
                engine.setSleeping(name == "sleep")
                return 1
            }
            let gestures = moods[name] ?? [PersonaGesture(rawValue: name)!]
            for gesture in gestures { engine.perform(gesture) }
            let duration = gestures.map(\.duration).max() ?? 1
            engine.reactionName = name
            engine.reactionUntil = .now.advanced(by: .seconds(duration))
            return duration
        }
        let first = play(names[0], on: self)
        guard names.count > 1 else { return }
        reactionTask = Task { [weak self] in
            var delay = first
            for name in names.dropFirst() {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                delay = play(name, on: self)
            }
        }
    }

    private func configure(_ c: UICommand) throws {
        var next = tuning
        let fields: [(Double?, WritableKeyPath<PersonaTuning, Double>, ClosedRange<Double>)] = [
            (c.leftEye, \.lEyeBlink, 0...1), (c.rightEye, \.rEyeBlink, 0...1),
            (c.smile, \.smileEyes, 0...1), (c.glow, \.glow, 0...1),
            (c.glowWidth, \.glowWidth, 0...1), (c.shading, \.shading, 0...1),
            (c.perspective, \.perspective, 400...4000), (c.size, \.headSize, 0.7...1.3),
            (c.minimumStay, \.minimumToolStay, 0...5)
        ]
        for (value, key, range) in fields {
            guard let value else { continue }
            guard range.contains(value) else { throw DisplayError("Parameter outside \(range)") }
            next[keyPath: key] = value
        }
        if let style = c.style {
            guard let match = ToolIconStyle.allCases.first(where: { $0.rawValue.lowercased() == style }) else { throw DisplayError("Use icon or circle") }
            next.toolStyle = match
        }
        if let theme = c.theme, !["system","light","dark"].contains(theme) { throw DisplayError("Use system, light or dark") }
        if let color = c.color {
            guard let tool = c.tool, !tool.isEmpty else { throw DisplayError("Specify the tool name") }
            let hex = color.hasPrefix("#") ? String(color.dropFirst()) : color
            guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { throw DisplayError("Use #RRGGBB") }
            toolAppearance[tool, default: ToolAppearance()].color = Color(red: Double(rgb >> 16)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255)
        }
        if let theme = c.theme { appearance = theme == "system" ? "" : theme }
        tuning = next
        interact()
    }
}
