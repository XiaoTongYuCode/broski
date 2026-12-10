import SwiftUI
import simd

public enum ToolIconStyle: String, CaseIterable, Sendable {
    case icon = "Icon"
    case circle = "Circle"
}

public struct ToolAppearance: Equatable {
    public var icon: Image?
    public var color: Color?

    public init(icon: Image? = nil, color: Color? = nil) {
        self.icon = icon
        self.color = color
    }
}

struct ToolPath {
    let landing: SIMD2<Double>
    let bend: Double
    var side: Double { landing.x < 0 ? -1 : 1 }

    func point(outward t: Double) -> SIMD2<Double> {
        landing + SIMD2(side * 0.46 * t, 4 * bend * t * (1 - t))
    }
}

/// Coordinates are relative to the head, in persona units. Both sides use
/// the same rectangle, mirrored about the head.
struct ToolArea: Equatable {
    let diameter: Double
    let horizontal: ClosedRange<Double>
    let vertical = -0.26...0.26

    init(_ layout: PersonaLayout) {
        diameter = min(0.115, 58 / layout.unit)
        horizontal = 0.285...max(0.285, min(0.68, layout.center.x / layout.unit - diameter * 0.75))
    }

    func contains(_ p: SIMD2<Double>) -> Bool {
        horizontal.contains(abs(p.x)) && vertical.contains(p.y)
    }

    // If random sampling misses a gap, check the vertices of the remaining
    // free region: rectangle corners, disc/edge and disc/disc intersections.
    func gaps(around points: [SIMD2<Double>], spacing r: Double) -> [SIMD2<Double>] {
        var result: [SIMD2<Double>] = []
        for side in [-1.0, 1.0] {
            let xs = [side * horizontal.lowerBound, side * horizontal.upperBound]
            let ys = [vertical.lowerBound, vertical.upperBound]
            for x in xs { for y in ys { result.append(SIMD2(x, y)) } }
            let local = points.filter { $0.x * side > 0 }
            for (i, p) in local.enumerated() {
                for x in xs where abs(x - p.x) <= r {
                    let dy = sqrt(max(0, r * r - pow(x - p.x, 2)))
                    result += [SIMD2(x, p.y + dy), SIMD2(x, p.y - dy)]
                }
                for y in ys where abs(y - p.y) <= r {
                    let dx = sqrt(max(0, r * r - pow(y - p.y, 2)))
                    result += [SIMD2(p.x + dx, y), SIMD2(p.x - dx, y)]
                }
                for q in local.prefix(i) {
                    let d = simd_distance(p, q)
                    guard d > 0, d <= 2 * r else { continue }
                    let mid = (p + q) / 2
                    let offset = SIMD2(p.y - q.y, q.x - p.x) * (sqrt(max(0, r * r - d * d / 4)) / d)
                    result += [mid + offset, mid - offset]
                }
            }
        }
        return result.filter { contains($0) }
    }
}

struct ToolCall: Identifiable {
    let id = UUID()
    let name: String
    let icon: Image
    var path: ToolPath
    var stack: UUID
    let start: Double
    let duration: Double
    let minimumStay: Double
    var departure: Double?

    // Sample once per call. Two slow frequencies on each axis keep the
    // motion continuous without making neighbouring icons bob in sync.
    private let phase = Double.random(in: 0..<(2 * .pi))
    private let speed = Double.random(in: 1.45...2.15)
    var driftRadius = 0.0

    func drift(at time: Double) -> SIMD2<Double> {
        let age = time - start - duration
        let settle = easeInOut(age / 0.42)
        let release = easeInOut(1 - (time - (departure ?? .infinity)) / 0.24)
        guard driftRadius > 0, settle > 0, release > 0 else { return .zero }
        let t = age * speed
        let x = 0.39 * sin(0.73 * t + phase) + 0.13 * sin(1.31 * t - phase)
        let y = 0.66 * sin(t - phase) + 0.18 * cos(0.47 * t + phase)
        return SIMD2(x, y) * (driftRadius * settle * release)
    }

    var exitTime: Double { (departure ?? .infinity) + duration }

    func progress(at time: Double) -> Double {
        let elapsed = time - start
        let remaining = exitTime - time
        return min(1, max(0, min(elapsed, remaining) / duration))
    }

    // Traverse the same quadratic path backwards on departure, including its speed curve.
    func position(at progress: Double, calm: Bool) -> SIMD2<Double> {
        path.point(outward: calm ? 0 : pow(1 - progress, 2.2))
    }
}

@MainActor
@Observable
final class ToolCalls {
    // Keep every completion handle, but publish only the exposed layers once
    // per display frame. A burst of calls then causes one SwiftUI list update.
    @ObservationIgnored private(set) var calls: [ToolCall] = []
    @ObservationIgnored private var indices: [UUID: Int] = [:]
    @ObservationIgnored private var stacks: [UUID: [Int]] = [:]
    @ObservationIgnored private var full = false
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var nextExit = Double.infinity
    private(set) var displayed: [ToolCall] = []
    static let layers = 3
    private(set) var liveGlass: Set<UUID> = []
    private(set) var frameTime = 0.0
    private(set) var driftTime = 0.0
    @ObservationIgnored private var canDrift = false
    private(set) var focus: UUID?
    private(set) var area = ToolArea(PersonaLayout(size: CGSize(width: 320, height: 640)))
    @ObservationIgnored private var nextLook = 0.0

    func begin(name: String, icon: Image, time: Double, minimumStay: Double, calm: Bool) -> UUID {
        let (path, stack) = placement()
        let call = ToolCall(name: name, icon: icon, path: path, stack: stack, start: time,
                            duration: calm ? 0.18 : 0.78, minimumStay: max(0, minimumStay))
        indices[call.id] = calls.count
        stacks[stack, default: []].append(calls.count)
        calls.append(call)
        dirty = true
        focus = call.id
        nextLook = time + call.duration + 0.44
        return call.id
    }

    func end(_ id: UUID, time: Double) {
        guard let index = indices[id], calls[index].departure == nil else { return }
        let call = calls[index]
        calls[index].departure = max(time, call.start + call.duration + call.minimumStay)
        nextExit = min(nextExit, calls[index].exitTime)
        dirty = true
    }

    private func placement(keeping previous: ToolCall? = nil) -> (ToolPath, UUID) {
        if !full {
            let points = stacks.values.compactMap { $0.last.map { calls[$0].path.landing } }
            if let landing = freePosition(avoiding: points) {
                return (flight(to: landing, avoiding: points), UUID())
            }
            // Occupancy stays identical until a position is released or resized.
            full = true
        }
        if let previous, let i = stacks[previous.stack]?.first,
           calls[i].path.landing == previous.path.landing {
            return (previous.path, previous.stack)
        }
        let stack = stacks.min { $0.value.count < $1.value.count }!
        let landing = calls[stack.value.last!].path.landing
        return (ToolPath(landing: landing, bend: Self.randomBend()), stack.key)
    }

    private func freePosition(avoiding points: [SIMD2<Double>]) -> SIMD2<Double>? {
        let preferred = min(0.48, area.horizontal.upperBound - 0.035)
        var best: SIMD2<Double>?
        var score = -Double.infinity
        // Score samples once. Reserve the exact intersection search for the
        // final full-size fit check when no random candidate works.
        for _ in 0..<48 {
            let p = SIMD2(Double.random(in: area.horizontal) * (Bool.random() ? 1 : -1),
                          Double.random(in: area.vertical))
            var gap = area.diameter * 1.55
            for q in points {
                gap = min(gap, simd_distance(p, q))
                if gap < area.diameter { break }
            }
            guard gap >= area.diameter else { continue }
            let value = gap - abs(abs(p.x) - preferred) * 0.22
            if value > score {
                best = p
                score = value
            }
        }
        if let best { return best }
        let minimum = area.diameter - 1e-9
        return area.gaps(around: points, spacing: area.diameter).first { p in
            !points.contains { simd_distance_squared(p, $0) < minimum * minimum }
        }
    }

    private static func randomBend() -> Double {
        Double.random(in: 0.045...0.125) * (Bool.random() ? 1 : -1)
    }

    private func flight(to landing: SIMD2<Double>, avoiding points: [SIMD2<Double>]) -> ToolPath {
        let others = points.filter { $0 != landing && $0.x * landing.x > 0 }
        func randomPath() -> ToolPath {
            ToolPath(landing: landing, bend: Self.randomBend())
        }
        var best = randomPath()
        var widest = -Double.infinity
        for _ in 0..<16 {
            let path = randomPath()
            var gap = Double.infinity
            for i in 1...16 {
                let p = path.point(outward: Double(i) / 16)
                for q in others { gap = min(gap, simd_distance(p, q)) }
            }
            if gap >= area.diameter * 1.1 { return path }
            if gap > widest {
                best = path
                widest = gap
            }
        }
        return best
    }

    func resize(to newArea: ToolArea) {
        guard area != newArea else { return }
        area = newArea
        redistribute()
    }

    // Keep valid front badges fixed. Offer newly available space to displaced
    // or covered calls, including when a different stack finishes.
    private func redistribute() {
        full = false
        stacks.removeAll(keepingCapacity: true)
        var displaced: [Int] = []
        var points: [SIMD2<Double>] = []
        for i in calls.indices.reversed() {
            let p = calls[i].path.landing
            if area.contains(p) && points.allSatisfy({ simd_distance(p, $0) + 1e-9 >= area.diameter }) {
                stacks[calls[i].stack] = [i]
                points.append(p)
            } else {
                displaced.append(i)
            }
        }
        for i in displaced {
            let (path, stack) = placement(keeping: calls[i])
            calls[i].path = path
            calls[i].stack = stack
            stacks[stack, default: []].append(i)
        }
        for key in Array(stacks.keys) { stacks[key]?.sort() }
        dirty = true
    }

    private func expire(at time: Double) {
        let oldCount = stacks.count
        calls.removeAll { time >= $0.exitTime }
        indices.removeAll(keepingCapacity: !calls.isEmpty)
        stacks.removeAll(keepingCapacity: !calls.isEmpty)
        nextExit = .infinity
        for i in calls.indices {
            indices[calls[i].id] = i
            stacks[calls[i].stack, default: []].append(i)
            nextExit = min(nextExit, calls[i].exitTime)
        }
        if stacks.count < oldCount {
            full = false
            if stacks.count < calls.count { redistribute() }
        }
        dirty = true
    }

    private func exposedLayers() -> [ToolCall] {
        stacks.values.flatMap { $0.suffix(Self.layers) }.sorted().map { calls[$0] }
    }

    // Split the free gap between neighbours. Compute this only when the
    // layout changes, keeping the per-tick work independent of hidden calls.
    private func prepareDrift() {
        let points = stacks.values.compactMap { $0.last.map { calls[$0].path.landing } }
        var radii: [UUID: Double] = [:]
        var layers = exposedLayers()
        for i in layers.indices {
            let stack = layers[i].stack
            if radii[stack] == nil {
                let p = layers[i].path.landing
                var radius = area.diameter * 0.095
                for q in points where q != p {
                    radius = min(radius, max(0, simd_distance(p, q) - area.diameter) * 0.45)
                }
                radii[stack] = radius
            }
            layers[i].driftRadius = radii[stack, default: 0]
        }
        canDrift = layers.contains { $0.driftRadius > 0.0001 }
        displayed = layers
    }

    // Newer calls draw last. Ease older layers back only while the incoming
    // badge is near its destination. Reversing the flight uncovers them.
    var depths: [UUID: Double] {
        var occupied: [UUID: Double] = [:]
        var result: [UUID: Double] = [:]
        for call in (dirty ? exposedLayers() : displayed).reversed() {
            result[call.id] = occupied[call.stack, default: 0]
            occupied[call.stack, default: 0] += easeInOut((call.progress(at: frameTime) - 0.46) / 0.48)
        }
        return result
    }

    func step(time: Double, calm: Bool) -> SIMD2<Double>? {
        guard !calls.isEmpty else { return nil }
        if time >= nextExit { expire(at: time) }
        if dirty {
            prepareDrift()
            // Bound the number of simultaneous backdrop filters. Give front
            // badges priority and keep the selection stable throughout flight.
            var seen = Set<UUID>()
            var front: [UUID] = []
            var rear: [UUID] = []
            for call in displayed.reversed() {
                if seen.insert(call.stack).inserted { front.append(call.id) }
                else { rear.append(call.id) }
            }
            liveGlass = Set((front + rear).prefix(displayed.count > 48 ? 12 : 24))
            dirty = false
            frameTime = time
        }
        // Only the offset modifier observes this slower clock. Flight, glass
        // and stacking keep their existing update cadence.
        let interval = displayed.count > 16 ? 1.0 / 15 : 1.0 / 30
        if !calm && canDrift && time - driftTime >= interval - 1e-8 {
            driftTime = time
        }
        // Publish the final landing frame, then pause the flight clock.
        if displayed.contains(where: { frameTime < $0.start + $0.duration || time >= ($0.departure ?? .infinity) }) {
            frameTime = time
        }
        // Follow the first part of departure, then hand attention to the next visible tool.
        func visible(_ call: ToolCall) -> Bool {
            time < (call.departure ?? .infinity) + call.duration * 0.38
        }
        var current = displayed.first { $0.id == focus }
        if current.map(visible) != true || time >= nextLook {
            let start = displayed.firstIndex { $0.id == focus }.map { $0 + 1 } ?? 0
            current = displayed[start...].first(where: visible) ?? displayed[..<start].first(where: visible)
            focus = current?.id
            nextLook = time + (calm ? 1.6 : 1.05)
        }
        guard let call = current else { return nil }
        let point = call.position(at: call.progress(at: time), calm: calm)
        let direction = simd_normalize(SIMD2(point.x, -point.y))
        return direction * (calm ? 0.55 : 1.06)
    }
}

struct ToolOverlay: View {
    let engine: PersonaEngine
    let layout: PersonaLayout
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tools = engine.tools
        let depths = tools.depths
        ForEach(tools.displayed) { call in
            badge(call, depth: depths[call.id, default: 0])
        }
    }

    private func badge(_ call: ToolCall, depth: Double) -> some View {
        let tools = engine.tools
        let progress = call.progress(at: tools.frameTime)
        let offset = call.position(at: progress, calm: engine.calm)
        let diameter = layout.unit * ToolArea(layout).diameter
        let recession: Double = 1 - pow(0.46, depth)
        let shiftScale = diameter * recession
        let shift = SIMD2<Double>(-call.path.side * 0.58 * shiftScale, -0.42 * shiftScale)
        let center = layout.headCenter + offset * layout.unit + shift
        let glass = engine.tuning.toolStyle == .circle
        let appearance = engine.toolAppearance[call.name]
        let dark = scheme == .dark
        let color = appearance?.color ?? (dark ? Color.white : .indigo)
        let icon = appearance?.icon ?? call.icon
        let focused = tools.focus == call.id
        let margin = min(center.x, 2 * layout.center.x - center.x)
        let edgeFade = easeInOut(margin / (diameter * 0.72))
        let iconSize = diameter * (glass ? 0.49 : 0.64)
        let flightScale: Double = engine.calm ? 1 : 0.72 + 0.28 * easeInOut(progress)
        let scale: Double = (1 - 0.22 * recession) * flightScale
        let opacity: Double = easeInOut(progress / 0.70) * edgeFade * (1 - 0.77 * recession)
        return icon.renderingMode(appearance?.color == nil ? nil : .template)
            .resizable().scaledToFit()
            .frame(width: iconSize, height: iconSize)
            .foregroundStyle(color)
            .frame(width: diameter, height: diameter)
            .background {
                if glass { glassBackground(dark: dark, focused: focused, live: tools.liveGlass.contains(call.id)) }
            }
            .scaleEffect(scale)
            .opacity(opacity)
            .position(x: center.x, y: center.y)
            .animation(engine.calm ? nil : .easeInOut(duration: 0.32), value: call.path.landing)
            .modifier(ToolDrift(tools: tools, call: call, unit: layout.unit * (1 - 0.55 * recession),
                                calm: engine.calm || (tools.displayed.count > 16 && depth > 0)))
            .accessibilityLabel(call.name)
    }

    private func glassBackground(dark: Bool, focused: Bool, live: Bool) -> some View {
        let tint = Color(white: dark ? 0.19 : 0.78).opacity(dark ? 0.25 : 0.32)
        let rim = LinearGradient(
            colors: [Color.white.opacity(0.86), Color.primary.opacity(0.09),
                     Color.white.opacity(0.54), Color.primary.opacity(0.13)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        return ZStack {
            if live {
                Circle().fill(Color.clear)
                    .glassEffect(.regular.tint(tint), in: .circle)
                    .clipShape(Circle())
            } else {
                Circle().fill(Color(white: dark ? 0.17 : 0.92).opacity(0.87))
            }
        }
        .overlay(Circle().strokeBorder(rim, lineWidth: focused ? 1.25 : 0.8))
        .animation(.easeInOut(duration: 0.26), value: focused)
    }
}

private struct ToolDrift: ViewModifier {
    let tools: ToolCalls
    let call: ToolCall
    let unit: Double
    let calm: Bool

    func body(content: Content) -> some View {
        let offset = calm || call.driftRadius == 0 ? SIMD2<Double>.zero : call.drift(at: tools.driftTime) * unit
        // At high density each step is already subpixel. Avoid allocating
        // a separate interpolation animation for every badge on every tick.
        content.offset(x: offset.x, y: offset.y)
            .animation(calm || tools.displayed.count > 16 ? nil : .linear(duration: 1.0 / 30), value: offset)
    }
}
