import Foundation
import SwiftUI
import Testing
@testable import BroskiPersona

@MainActor struct PersonaToolTests {
    private func send(_ engine: PersonaEngine, _ args: [String: Any]) throws {
        try engine.handleUI(JSONSerialization.data(withJSONObject: args))
    }

    @Test func idleBoundaryAndPassiveObservations() throws {
        let e = PersonaEngine()
        let start = e.lastInteraction
        #expect(e.autoSleepSeconds == 120)
        e.attend(to: .zero, source: .face)
        try send(e, ["action":"state"])
        #expect(e.lastInteraction == start)
        e.checkIdle(at: start.advanced(by: .seconds(119)))
        #expect(!e.isAsleep)
        e.checkIdle(at: start.advanced(by: .seconds(120)))
        #expect(e.isAsleep)
        for _ in 0..<50 { e.step(0.04) }
        #expect(e.pose.blinkL > 0.99 && e.pose.blinkR > 0.99)
        try send(e, ["action":"state"])
        #expect(e.isAsleep)
        e.attend(to: .zero, source: .pointer)
        #expect(!e.isAsleep)
        e.autoSleepSeconds = 0
        e.checkIdle(at: .now.advanced(by: .seconds(86400)))
        #expect(!e.isAsleep)
    }

    @Test func listeningToolsAndLeaseRecovery() throws {
        let e = PersonaEngine()
        e.autoSleepSeconds = 2
        e.listening = true
        e.checkIdle(at: .now.advanced(by: .seconds(10)))
        #expect(!e.isAsleep)
        e.listening = false
        try send(e, ["action":"run","run":"a","phase":"start","calls":["1":"read"]])
        try send(e, ["action":"run","run":"a","phase":"heartbeat","calls":["1":"read"]])
        #expect(e.activeCalls.count == 1)
        e.checkIdle(at: .now.advanced(by: .seconds(10)))
        #expect(!e.isAsleep)
        e.checkIdle(at: .now.advanced(by: .seconds(50)))
        #expect(e.activeCalls.isEmpty && e.remoteRuns.isEmpty)
    }

    @Test func allGesturesAndExplicitSleep() throws {
        let e = PersonaEngine()
        for g in PersonaGesture.allCases {
            try send(e, ["action":"reaction","gesture":g.rawValue])
            if g != .sleep { #expect(e.reactionName == g.rawValue) }
        }
        try send(e, ["action":"reaction","gesture":"sleep"])
        #expect(e.isAsleep)
        try send(e, ["action":"reaction","gesture":"happy"])
        #expect(!e.isAsleep && e.reactionName == "happy")
        for _ in 0..<40 { e.step(0.04) }
        #expect(e.pose.smile > 0)
        try send(e, ["action":"reaction","gesture":"wake"])
        #expect(!e.isAsleep)
    }

    @Test func tuningAndValidation() throws {
        let e = PersonaEngine()
        try send(e, ["action":"tune","size":1.2,"glow":0.3,"theme":"dark"])
        #expect(e.tuning.headSize == 1.2 && e.appearance == "dark")
        #expect(throws: DisplayError.self) { try send(e, ["action":"tune","size":10,"glow":0.9]) }
        #expect(e.tuning.glow == 0.3)
        try send(e, ["action":"gaze","x":-1,"y":1])
        #expect(e.directedLook?.point == SIMD2(-1,1))
        try send(e, ["action":"reset"])
        #expect(e.tuning == PersonaTuning() && e.directedLook == nil)
    }
}

extension PersonaToolTests {
    @Test func automaticExpressionsFollowActivityAndRecover() throws {
        let e = PersonaEngine()
        e.listening = true
        #expect(e.currentReaction == "listen")
        for _ in 0..<45 { e.step(0.04) }
        try send(e, ["action":"run","run":"a","phase":"start","thinking":true])
        #expect(e.currentReaction == "think")
        for _ in 0..<100 { e.step(0.04) }
        #expect(e.pose.squint > 0.2)
        e.heardSpeech()
        #expect(e.currentReaction == "listen")
        e.listening = false
        try send(e, ["action":"run","run":"a","phase":"toolError","thinking":true])
        #expect(e.currentReaction == "surprised")
        for _ in 0..<10 { e.step(0.04) }
        #expect(e.pose.eyeScale > 1.1)
        for _ in 0..<80 { e.step(0.04) }
        #expect(e.currentReaction == "think")
        try send(e, ["action":"run","run":"a","phase":"model","thinking":false])
        #expect(e.currentReaction == "idle")
        try send(e, ["action":"run","run":"a","phase":"model","thinking":true])
        e.checkIdle(at: .now.advanced(by: .seconds(46)))
        #expect(e.thinkingRuns.isEmpty)
    }

    @Test func spontaneousMovementRespectsSleepAndExplicitCommands() throws {
        let e = PersonaEngine()
        e.autoSleepSeconds = 0
        let last = e.lastInteraction
        let due = e.nextIdleGesture
        e.checkIdle(at: due - .seconds(1))
        #expect(e.automaticGesture == nil)
        e.checkIdle(at: due)
        #expect(e.automaticGesture == .tilt || e.automaticGesture == .lookAround)
        #expect((Duration.seconds(60)...Duration.seconds(300)).contains(e.nextIdleGesture - due))
        #expect(e.lastInteraction == last)
        try send(e, ["action":"reaction","gesture":"lookAround"])
        #expect(e.currentReaction == "lookAround")
        #expect(e.automaticGesture == nil)
        e.setSleeping(true)
        e.checkIdle(at: due + .seconds(600))
        #expect(e.isAsleep && e.automaticGesture == nil)
        e.setSleeping(false)
        #expect(e.nextIdleGesture > .now)
        e.calm = true
        e.checkIdle(at: e.nextIdleGesture)
        #expect(e.automaticGesture == nil)
    }
}

#if os(macOS)
extension PersonaToolTests {
    @Test func localControlDefaultsOnAndRemembersOptOut() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = DisplaySocket(defaults: defaults)
        #expect(first.enabled)
        first.enabled = false
        #expect(!DisplaySocket(defaults: defaults).enabled)
        #expect(DisplaySocket(defaults: defaults, forceEnabled: true).enabled)
        #expect(!DisplaySocket(defaults: defaults).enabled)
        first.enabled = true
        #expect(DisplaySocket(defaults: defaults).enabled)
    }
}
#endif
