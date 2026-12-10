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
