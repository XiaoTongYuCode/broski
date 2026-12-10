import Foundation
import SwiftUI
import Observation
import simd

/// The live parameters exposed in the tuning panel. Names follow the original Rive rig.
public struct PersonaTuning: Equatable, Sendable {
    public var lEyeBlink: Double = 0      // 0…1, added on top of animation
    public var rEyeBlink: Double = 0
    public var smileEyes: Double = 0
    public var glow: Double = 0.75
    public var glowWidth: Double = 0.5
    public var shading: Double = 0
    public var perspective: Double = 2800
    public var headSize: Double = 1
    public var minimumToolStay: Double = 1
    public var toolStyle: ToolIconStyle = .circle

    public init() {}
}

/// Where Broski is looking, and why.
public enum AttentionSource: String, Sendable {
    case idle, pointer, face, joystick, tool
}

/// Drives Broski: idle life, attention, gesture clips, smoothing. One instance per persona view.
/// Call `perform(_:)` to trigger a gesture and `attend(to:source:)` to give Broski something to
/// look at. The renderer reads `pose` every frame.
@MainActor
@Observable
public final class PersonaEngine {
    public var tuning = PersonaTuning()
    public var toolAppearance: [String: ToolAppearance] = [:]
    let tools = ToolCalls()
    public let windows = ToolWindows()
    public let conversation = Conversation()
    private var tracking: AttentionSource = .idle
    public var attention: AttentionSource { tools.focus == nil && (tracking == .face || windows.look == nil) ? tracking : .tool }
    public private(set) var isAsleep = false
    /// Reduce idle motion (respect Reduce Motion).
    public var calm = false

    @ObservationIgnored private(set) var pose = Pose()
    @ObservationIgnored private var clips: [(gesture: PersonaGesture, start: Double)] = []
    @ObservationIgnored private var time = 0.0
    @ObservationIgnored private var target: SIMD2<Double>?
    @ObservationIgnored private var targetSetAt = 0.0
    @ObservationIgnored private var nextBlink = 1.08
    @ObservationIgnored private var nextSaccade = 0.8
    @ObservationIgnored private var saccade = SIMD2<Double>.zero
    @ObservationIgnored private var springs = Springs()

    @ObservationIgnored var thinkingRuns = Set<String>()
    @ObservationIgnored var nextIdleGesture = ContinuousClock.now.advanced(by: .seconds(Int.random(in: 60...300)))
    @ObservationIgnored private var spontaneous: (gesture: PersonaGesture, start: Double)?
    @ObservationIgnored private var sustained: (gesture: PersonaGesture, start: Double)?
    @ObservationIgnored private var speechUntil = 0.0
    @ObservationIgnored private var surpriseUntil = 0.0

    func heardSpeech() { speechUntil = time + 1.4 }

    func toolFailed() {
        guard !isAsleep, time >= surpriseUntil else { return }
        surpriseUntil = time + PersonaGesture.surprised.duration
        spontaneous = nil
    }

    // Keep a quiet, open microphone from masking a model turn.
    var automaticGesture: PersonaGesture? {
        guard !isAsleep else { return nil }
        if time < surpriseUntil { return .surprised }
        if reactionName != nil, ContinuousClock.now < reactionUntil { return nil }
        if listening && time < speechUntil { return .listen }
        if !thinkingRuns.isEmpty { return .think }
        if let clip = spontaneous, time - clip.start < clip.gesture.duration { return clip.gesture }
        return nil
    }

    var currentReaction: String {
        automaticGesture?.rawValue ?? (ContinuousClock.now < reactionUntil ? reactionName ?? "idle" : "idle")
    }

    private func idleGesture(at now: ContinuousClock.Instant) {
        guard !isAsleep, !calm, now >= nextIdleGesture, now >= reactionUntil,
              remoteRuns.isEmpty, activeCalls.isEmpty, tools.displayed.isEmpty,
              now >= (directedLook?.until ?? lastInteraction), automaticGesture == nil,
              tracking != .joystick else { return }
        // Ambient movement must never count as user activity or postpone sleep.
        spontaneous = (Bool.random() ? .tilt : .lookAround, time)
        nextIdleGesture = now.advanced(by: .seconds(Int.random(in: 60...300)))
    }

    private func automaticPose() -> PoseDelta {
        let gesture = automaticGesture
        if gesture != .tilt && gesture != .lookAround { spontaneous = nil }
        if sustained?.gesture != gesture { sustained = gesture.map { ($0, time) } }
        guard let clip = sustained else { return PoseDelta() }
        let elapsed = time - clip.start
        switch clip.gesture {
        case .think, .listen:
            // Hold the pose through long utterances and inference. Keep the glow
            // moving without restarting the head movement on every token.
            let phase = min(elapsed, 0.7)
            var delta = clip.gesture.delta(at: phase)
            let strength = envelope(phase / clip.gesture.duration, attack: 0.18)
            delta.glow = strength * (0.28 + 0.16 * sin(elapsed * 4))
            return delta
        case .surprised: return clip.gesture.delta(at: clip.gesture.duration - (surpriseUntil - time))
        default: return clip.gesture.delta(at: time - (spontaneous?.start ?? clip.start))
        }
    }

    @ObservationIgnored var voiceResponse = PoseDelta()

    public init() {
        windows.onInteraction = { [weak self] in self?.interact() }
    }

    public var autoSleepSeconds = 120 {
        didSet { lastInteraction = .now }
    }
    public var listening = false {
        didSet {
            if listening {
                interact()
                if remoteRuns.isEmpty { heardSpeech() }
            } else {
                speechUntil = 0
                lastInteraction = .now
            }
        }
    }
    public var appearance = ""
    @ObservationIgnored var lastInteraction = ContinuousClock.now
    @ObservationIgnored var activeCalls = Set<UUID>()
    @ObservationIgnored var remoteRuns: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored var remoteIcons: [String: [String: UUID]] = [:]
    @ObservationIgnored var directedLook: (point: SIMD2<Double>, until: ContinuousClock.Instant)?
    @ObservationIgnored var reactionTask: Task<Void, Never>?
    @ObservationIgnored var reactionName: String?
    @ObservationIgnored var reactionUntil = ContinuousClock.now

    public func interact() {
        lastInteraction = .now
        if isAsleep { wake() }
    }

    public func noteInput() { lastInteraction = .now }

    public func checkIdle(at now: ContinuousClock.Instant = .now) {
        for key in Array(remoteRuns.keys) where remoteRuns[key]! <= now {
            finishRemoteRun(key)
        }
        defer { idleGesture(at: now) }
        guard autoSleepSeconds > 0, !isAsleep, !listening, activeCalls.isEmpty,
              remoteRuns.isEmpty, now >= reactionUntil, now >= (directedLook?.until ?? lastInteraction),
              now >= lastInteraction.advanced(by: .seconds(autoSleepSeconds)) else { return }
        sleep()
    }

    func setSleeping(_ sleeping: Bool) {
        lastInteraction = .now
        if sleeping != isAsleep { sleeping ? sleep() : wake() }
    }

    // MARK: Public control

    /// Supply a symbol or asset image. Each invocation gets its own completion handle.
    public func beginTool(_ name: String, icon: Image) -> UUID {
        interact()
        let id = tools.begin(name: name, icon: icon, time: time, minimumStay: tuning.minimumToolStay, calm: calm)
        activeCalls.insert(id)
        return id
    }

    /// Call on success, failure or cancellation. Fast calls still get their full stay.
    public func endTool(_ id: UUID) {
        if activeCalls.remove(id) != nil { lastInteraction = .now }
        tools.end(id, time: time)
    }

    public func perform(_ gesture: PersonaGesture) {
        if gesture == .sleep {
            reactionTask?.cancel()
            setSleeping(!isAsleep)
            return
        }
        interact()
        spontaneous = nil
        reactionName = gesture.rawValue
        reactionUntil = ContinuousClock.now.advanced(by: .seconds(gesture.duration))
        // Restarting a gesture that is already playing restarts it rather than stacking.
        clips.removeAll { $0.gesture == gesture }
        clips.append((gesture, time))
    }

    /// Look at a point. `point` is -1…1 on both axes relative to the head, +y up. Pass nil to let go.
    public func attend(to point: SIMD2<Double>?, source: AttentionSource) {
        if let point {
            // A deliberate interaction wakes a sleeping Broski.
            if source != .face { interact(); directedLook = nil }
            if tools.focus == nil, tracking == .idle || tracking == .face, source != tracking, source != .face {
                clips.append((.blink, time))
            }
            target = simd_clamp(point, SIMD2(-1.2, -1.2), SIMD2(1.2, 1.2))
            targetSetAt = time
            tracking = source
        } else if source == tracking {
            target = nil
            tracking = .idle
        }
    }

    // MARK: Frame step

    struct Pose {
        var yaw = 0.0, pitch = 0.0, roll = 0.0, lift = 0.0, lean = 0.0
        var blinkL = 0.0, blinkR = 0.0, smile = 0.0, squint = 0.0
        var eyeScale = 1.0, glow = 0.75, glowWidth = 0.5
        var eye = SIMD2<Double>.zero
        var breath = 0.0
        var bodyShift = 0.0
        var time = 0.0
        var arrival = 0.0
        var visibility = 0.0
        var defocus = 0.0
    }

    // Reading needs only the idle breathing and blink animation. Keep full
    // motion for the entrance, gestures, tracking and active tool animations.
    var renderFPS: Int {
        if isAsleep, time - sleepStart > 2, tools.displayed.isEmpty { return 10 }
        if time > 2, windows.count > 0, clips.isEmpty, tools.displayed.isEmpty,
           tracking == .idle, automaticGesture == nil, voiceResponse == PoseDelta() { return windows.count > 1 ? 20 : 30 }
        return tools.displayed.count > 16 || calm ? 60 : 120
    }

    func step(_ rawDt: Double) {
        let dt = min(max(rawDt, 0), 1.0 / 20)
        time += dt
        let deg = Double.pi / 180
        let motion = calm ? 0.35 : 1.0

        // Attention gives up after a while without updates (pointer left, face lost).
        let expires = tracking == .face || (tracking == .pointer && tools.focus == nil)
        if expires, time - targetSetAt > 2.5 {
            target = nil
            tracking = .idle
        }

        // Idle wander: slow, layered sines read as "alive" without looking mechanical.
        let wanderX: Double = sin(time * 0.31) * 0.6 + sin(time * 0.73 + 1.3) * 0.4
        let wanderY: Double = sin(time * 0.23 + 0.7) * 0.5 + sin(time * 0.61) * 0.3
        let wander = SIMD2<Double>(wanderX, wanderY) * (0.22 * motion)

        var look = target ?? wander

        // Clips.
        clips.removeAll { time - $0.start > $0.gesture.duration }
        var d = PoseDelta()
        if !isAsleep {
            d = voiceResponse
            d.lean *= motion
            d.roll *= motion
            d.pitch *= motion
            d.lift *= motion
        }
        d.add(automaticPose())
        for clip in clips { d.add(clip.gesture.delta(at: time - clip.start)) }
        if isAsleep { d.add(PersonaGesture.sleep.delta(at: time - sleepStart)) }


        let wasWatchingTool = tools.focus != nil
        let toolLook = tools.step(time: time, calm: calm) ?? (tracking == .face ? nil : windows.look)
        if let toolLook, !isAsleep { look = toolLook }
        // A display can guide idle gaze, but must not pin the eyes during a glance.
        if let l = d.look, tools.focus == nil { look = simd_mix(look, l, SIMD2(repeating: d.lookWeight)) }
        if wasWatchingTool, tools.focus == nil, tracking == .pointer { targetSetAt = time }

        if let directedLook, !isAsleep, ContinuousClock.now < directedLook.until {
            look = directedLook.point
        }

        // Idle blinking and tiny eye darts.
        if !isAsleep, time >= nextBlink {
            clips.append((Double.random(in: 0...1) < 0.15 ? .doubleBlink : .blink, time))
            nextBlink = time + Double.random(in: 2.2...5.5)
        }
        if time >= nextSaccade {
            saccade = SIMD2(Double.random(in: -0.25...0.25), Double.random(in: -0.18...0.18)) * motion
            nextSaccade = time + Double.random(in: 0.6...2.4)
        }

        let headYaw = look.x * 23 * deg + d.yaw
        let headPitch = look.y * 15 * deg + d.pitch
        let headRoll = -look.x * 5 * deg + d.roll + sin(time * 0.5) * 1.2 * deg * motion
        let eye = simd_clamp(look * 0.9 + (target == nil && toolLook == nil ? saccade : saccade * 0.3), SIMD2(-1, -1), SIMD2(1, 1))
        let breath = sin(time * 2 * .pi / 4.2) * motion

        let s = springs
        var p = pose
        // Eyes lead, the head follows, the body trails: one target driving all three.
        p.eye = SIMD2(s.eyeX.step(eye.x, dt, 18), s.eyeY.step(eye.y, dt, 18))
        p.yaw = s.yaw.step(headYaw, dt, 6.5)
        p.pitch = s.pitch.step(headPitch, dt, 6.5)
        p.roll = s.roll.step(headRoll, dt, 5.5)
        p.lift = s.lift.step(d.lift + breath * 0.006, dt, 7)
        p.lean = s.lean.step(d.lean, dt, 6)
        p.bodyShift = s.body.step(look.x * 0.022 + d.roll * 0.03, dt, 3)

        p.blinkL = clamp(max(d.blinkL, 0) + tuning.lEyeBlink, 0, 1)
        p.blinkR = clamp(max(d.blinkR, 0) + tuning.rEyeBlink, 0, 1)
        p.smile = s.smile.step(clamp(d.smile + tuning.smileEyes, 0, 1), dt, 12)
        p.squint = s.squint.step(clamp(d.squint, 0, 1), dt, 12)
        p.eyeScale = s.eyeScale.step(1 + d.eyeScale, dt, 16)
        p.glow = s.glow.step(clamp(tuning.glow + d.glow, 0, 1.6), dt, 8)
        p.glowWidth = tuning.glowWidth
        p.breath = breath

        // The eyes open before the head finishes turning toward its live target.
        // Apply the entrance over the springs so ongoing gestures blend through.
        let arrival = calm ? 1 : 1 - pow(max(0, 1 - time / 1.06), 2.35)
        let turn = calm ? 1 : easeInOut((time - 0.18) / 0.58)
        let eyesOpen = calm ? 1 : easeInOut((time - 0.29) / 0.20)
        p.arrival = arrival
        p.visibility = calm ? 1 : easeInOut(time / 0.35)
        p.defocus = calm ? 0 : 1 - easeInOut(time / 0.43)
        p.yaw = p.yaw * turn - 21 * deg * (1 - turn)
        p.pitch = p.pitch * turn - 12 * deg * (1 - turn)
        p.roll += 6 * deg * (1 - turn)
        p.blinkL = 1 - (1 - p.blinkL) * eyesOpen
        p.blinkR = 1 - (1 - p.blinkR) * eyesOpen
        p.time = time
        pose = p
    }

    // MARK: Sleep

    @ObservationIgnored private var sleepStart = 0.0

    private func sleep() {
        spontaneous = nil
        sustained = nil
        surpriseUntil = 0
        speechUntil = 0
        reactionName = nil
        reactionUntil = .now
        directedLook = nil
        clips.removeAll()
        isAsleep = true
        sleepStart = time
    }

    private func wake() {
        nextIdleGesture = .now.advanced(by: .seconds(Int.random(in: 60...300)))
        isAsleep = false
        clips.removeAll()
        clips.append((.surprised, time))
        clips.append((.doubleBlink, time + 0.1))
    }
}

private func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { min(max(x, lo), hi) }

// MARK: - Springs

/// A critically damped spring per animated channel, so every value eases in and is interruptible.
final class Spring {
    var value: Double
    var velocity = 0.0
    init(_ value: Double = 0) { self.value = value }

    /// Advance towards `target`. `omega` is the natural frequency (higher = snappier).
    func step(_ target: Double, _ dt: Double, _ omega: Double) -> Double {
        // Semi-implicit integration with sub-steps keeps it stable at low frame rates.
        let steps = max(1, Int(ceil(dt / (1.0 / 240))))
        let h = dt / Double(steps)
        for _ in 0..<steps {
            let accel = omega * omega * (target - value) - 2 * omega * velocity
            velocity += accel * h
            value += velocity * h
        }
        return value
    }
}

struct Springs {
    let eyeX = Spring(), eyeY = Spring()
    let yaw = Spring(), pitch = Spring(), roll = Spring()
    let lift = Spring(), lean = Spring(), body = Spring()
    let smile = Spring(), squint = Spring()
    let eyeScale = Spring(1), glow = Spring(0.75)
}
