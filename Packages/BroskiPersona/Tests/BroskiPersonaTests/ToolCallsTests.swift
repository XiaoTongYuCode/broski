import SwiftUI
import simd
import Testing
@testable import BroskiPersona

@MainActor
struct ToolCallsTests {
    @Test func fastCompletionWaitsAtDestinationAndReverses() throws {
        let tools = ToolCalls()
        let id = tools.begin(name: "Search", icon: Image(systemName: "magnifyingglass"),
                             time: 0, minimumStay: 1.7, calm: false)
        tools.end(id, time: 0.05)
        tools.end(id, time: 10)
        let call = try #require(tools.calls.first)
        let departure = try #require(call.departure)
        #expect(departure == call.duration + 1.7)
        #expect(call.progress(at: departure - 0.01) == 1)
        let incoming = call.progress(at: call.duration * 0.4)
        let outgoing = call.progress(at: departure + call.duration * 0.6)
        #expect(abs(incoming - outgoing) < 0.00001)
        #expect(call.position(at: 1, calm: false) == call.path.point(outward: 0))
        #expect(call.position(at: 0, calm: true) == call.path.point(outward: 0))
    }

    @Test func concurrentCallsOwnAttentionAndReleaseIndependently() throws {
        let engine = PersonaEngine()
        func advance(_ frames: Int) {
            for _ in 0..<frames { engine.step(1.0 / 60) }
        }
        advance(90)
        let icon = Image(systemName: "folder")
        let first = engine.beginTool("Files", icon: icon)
        let second = engine.beginTool("Files", icon: icon)
        #expect(first != second)
        engine.attend(to: SIMD2(-1, 0), source: .face)
        advance(50)
        #expect(engine.attention == .tool)
        #expect(engine.tools.focus == second)
        engine.attend(to: SIMD2(1, 0), source: .pointer)
        advance(40)
        #expect(engine.tools.focus == first)
        engine.endTool(first)
        advance(120)
        #expect(engine.tools.calls.map(\.id) == [second])
        #expect(engine.tools.focus == second)
        engine.endTool(second)
        advance(65)
        #expect(engine.tools.calls.isEmpty)
        #expect(engine.attention == .pointer)
        #expect(engine.pose.yaw > 0)
    }

    @Test func nineToolsUseBothSidesWithoutStacking() {
        for _ in 0..<30 {
            let tools = ToolCalls()
            tools.resize(to: ToolArea(PersonaLayout(size: CGSize(width: 577, height: 507))))
            for _ in 0..<9 {
                _ = tools.begin(name: "Search", icon: Image(systemName: "magnifyingglass"),
                                time: 0, minimumStay: 1, calm: false)
            }
            #expect(Set(tools.calls.map(\.stack)).count == 9)
            for (i, call) in tools.calls.enumerated() {
                #expect(tools.area.contains(call.path.landing))
                for other in tools.calls.prefix(i) {
                    #expect(simd_distance(call.path.landing, other.path.landing) >= tools.area.diameter - 1e-9)
                }
            }
        }
    }

    @Test func wideningAndVacanciesUncoverTools() throws {
        let tools = ToolCalls()
        tools.resize(to: ToolArea(PersonaLayout(size: CGSize(width: 320, height: 720))))
        let icon = Image(systemName: "folder")
        while Set(tools.calls.map(\.stack)).count == tools.calls.count && tools.calls.count < 40 {
            _ = tools.begin(name: "Files", icon: icon, time: 0, minimumStay: 0, calm: false)
        }
        let groups = Dictionary(grouping: tools.calls, by: \.stack)
        #expect(groups.count == tools.calls.count - 1)
        let points = groups.values.compactMap { $0.first?.path.landing }
        for side in [-1.0, 1.0] {
            for x in stride(from: tools.area.horizontal.lowerBound, through: tools.area.horizontal.upperBound, by: 0.005) {
                for y in stride(from: -0.26, through: 0.26, by: 0.005) {
                    let p = SIMD2(side * x, y)
                    if !points.contains(where: { simd_distance(p, $0) <= tools.area.diameter }) {
                        Issue.record("Stacked with free space at \(p)")
                        return
                    }
                }
            }
        }
        let single = try #require(groups.values.first { $0.count == 1 }?.first)
        tools.end(single.id, time: 1)
        _ = tools.step(time: 2, calm: false)
        #expect(Set(tools.calls.map(\.stack)).count == tools.calls.count)
        for _ in 0..<4 {
            _ = tools.begin(name: "Files", icon: icon, time: 2, minimumStay: 0, calm: false)
        }
        tools.resize(to: ToolArea(PersonaLayout(size: CGSize(width: 1100, height: 860))))
        #expect(Set(tools.calls.map(\.stack)).count == tools.calls.count)
    }

    @Test func crowdedCallsRecedeAndReturnAsTheFrontLeaves() throws {
        let tools = ToolCalls()
        tools.resize(to: ToolArea(PersonaLayout(size: CGSize(width: 320, height: 720))))
        for index in 0..<32 {
            if Set(tools.calls.map(\.stack)).count < tools.calls.count { break }
            _ = tools.begin(name: "Tool \(index)", icon: Image(systemName: "folder"),
                            time: 0, minimumStay: 1, calm: false)
        }
        let groups = Dictionary(grouping: tools.calls, by: \.stack)
        #expect(groups.count >= 4)
        let stack = try #require(groups.values.first { $0.count >= 2 })
        let front = try #require(stack.last)
        let behind = stack[stack.count - 2]
        #expect(tools.depths[behind.id] == 0)
        _ = tools.step(time: 1, calm: false)
        #expect(tools.depths[front.id] == 0)
        #expect(tools.depths[behind.id] == 1)
        tools.end(front.id, time: 2)
        _ = tools.step(time: 2 + front.duration * 0.3, calm: false)
        let partial = try #require(tools.depths[behind.id])
        #expect(partial > 0 && partial < 1)
        _ = tools.step(time: 3, calm: false)
        #expect(tools.depths[behind.id] == 0)
        #expect(tools.depths[front.id] == nil)
    }

    @Test func burstKeepsRenderingBoundedAndReleasesEveryHandle() {
        let tools = ToolCalls()
        let icon = Image(systemName: "folder")
        let ids = (0..<1000).map { _ in
            tools.begin(name: "Files", icon: icon, time: 0, minimumStay: 1, calm: false)
        }
        _ = tools.step(time: 1, calm: false)
        #expect(tools.calls.count == ids.count)
        #expect(tools.displayed.count <= Set(tools.calls.map(\.stack)).count * ToolCalls.layers)
        #expect(tools.liveGlass.count <= 24)
        let settled = tools.frameTime
        _ = tools.step(time: 1.2, calm: false)
        #expect(tools.frameTime == settled)
        tools.resize(to: ToolArea(PersonaLayout(size: CGSize(width: 950, height: 620))))
        for id in ids.dropFirst().reversed() { tools.end(id, time: 2) }
        _ = tools.step(time: 3, calm: false)
        #expect(tools.displayed.map(\.id) == [ids[0]])
        #expect(tools.focus == ids[0])
        tools.end(ids[0], time: 3)
        _ = tools.step(time: 4, calm: false)
        #expect(tools.calls.isEmpty)
        #expect(tools.displayed.isEmpty)
        #expect(tools.liveGlass.isEmpty)
        #expect(tools.focus == nil)
    }

    @Test func driftIsContinuousBoundedAndStopsOnDeparture() throws {
        let tools = ToolCalls()
        let id = tools.begin(name: "Search", icon: Image(systemName: "magnifyingglass"),
                             time: 0, minimumStay: 1, calm: false)
        tools.end(id, time: 8)
        _ = tools.step(time: 1, calm: false)
        let call = try #require(tools.displayed.first)
        #expect(call.drift(at: call.duration) == .zero)
        #expect(call.drift(at: 8.25) == .zero)
        var previous = SIMD2<Double>.zero
        var peak = 0.0
        for tick in 0...840 {
            let offset = call.drift(at: Double(tick) / 100)
            peak = max(peak, simd_length(offset))
            #expect(simd_distance(previous, offset) < call.driftRadius * 0.1)
            previous = offset
        }
        #expect(peak > call.driftRadius * 0.3)
        #expect(peak <= call.driftRadius)
        let clock = tools.driftTime
        _ = tools.step(time: 2, calm: true)
        #expect(tools.driftTime == clock)
        _ = tools.step(time: 3, calm: false)
        #expect(tools.driftTime > clock)
    }

    @Test func driftLeavesRoomBetweenIndependentBadges() {
        let tools = ToolCalls()
        for _ in 0..<20 {
            _ = tools.begin(name: "Files", icon: Image(systemName: "folder"),
                            time: 0, minimumStay: 1, calm: false)
        }
        _ = tools.step(time: 2, calm: false)
        for (i, a) in tools.displayed.enumerated() {
            for b in tools.displayed.prefix(i) where a.stack != b.stack {
                let gap = simd_distance(a.path.landing, b.path.landing) - tools.area.diameter
                #expect(a.driftRadius + b.driftRadius <= gap + 1e-9)
            }
        }
    }
}
