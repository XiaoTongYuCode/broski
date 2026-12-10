import Foundation
import Vision
import simd

/// Coordinates are mirrored into the user's frame. Measure the finger gap in
/// palm lengths so moving closer to the camera doesn't look like a pinch.
struct HandSample: Sendable {
    let palm: SIMD2<Double>
    let gap: Double?
    let time: Double

    static func read(_ hand: VNHumanHandPoseObservation, aspect: Double, time: Double) -> Self? {
        func point(_ joint: VNHumanHandPoseObservation.JointName) -> SIMD2<Double>? {
            guard let p = try? hand.recognizedPoint(joint), p.confidence >= 0.45 else { return nil }
            return SIMD2(1 - Double(p.location.x), Double(p.location.y) / aspect)
        }
        guard let wrist = point(.wrist), let knuckle = point(.middleMCP) else { return nil }
        let length = simd_distance(wrist, knuckle)
        guard length > 0.035 else { return nil }
        var gap: Double?
        if let thumb = point(.thumbTip), let index = point(.indexTip) {
            gap = min(2, simd_distance(thumb, index) / length)
        }
        return Self(palm: (wrist + knuckle) / 2, gap: gap, time: time)
    }
}

struct HandGestures {
    enum Action: Equatable {
        case move(Int), zoom(Double)
    }

    private var history: [HandSample] = []
    private var last: HandSample?
    private var quietUntil = 0.0
    private var filteredGap: Double?
    private var anchor: (gap: Double, zoom: Double)?
    private var pinching = false
    private var minimumZoom = 0.65

    mutating func update(_ sample: HandSample?, zoom: Double) -> Action? {
        guard let s = sample else { return nil }
        guard s.time >= quietUntil else { return nil }
        if let last, s.time <= last.time || s.time - last.time > 0.22 ||
            simd_distance(s.palm, last.palm) > 0.32 {
            self = Self()
        }
        defer { last = s }
        history.removeAll { s.time - $0.time > 0.42 }
        history.append(s)
        guard let first = history.first else { return nil }
        let travel = s.palm - first.palm
        let horizontal = abs(travel.x) > 1.65 * abs(travel.y)
        // A short, fast flick and a longer sweep both count. Compare recent
        // points too, since the hand often rests in view before a flick.
        let flick = history.dropLast(2).contains { prior in
            let d = s.palm - prior.palm
            return s.time - prior.time <= 0.19 && abs(d.x) >= 0.095 &&
                abs(d.x) > 2 * abs(d.y) && d.x * travel.x > 0
        }
        if history.count >= 3, horizontal, abs(travel.x) >= 0.14 || flick {
            self = Self()
            quietUntil = s.time + 0.58
            return .move(travel.x < 0 ? 1 : -1)
        }

        // While the palm is travelling, finger foreshortening is unreliable.
        guard simd_length(travel) < 0.085, let gap = s.gap else {
            anchor = nil
            filteredGap = nil
            pinching = false
            return nil
        }
        let filtered = (filteredGap ?? gap) * 0.4 + gap * 0.6
        filteredGap = filtered
        guard let start = anchor else {
            minimumZoom = zoom >= WindowOrbit.fillZoom ? 1 : 0.65
            anchor = (filtered, min(zoom, WindowOrbit.fillZoom))
            return nil
        }
        let delta = filtered - start.gap
        if !pinching {
            guard history.count >= 3, abs(delta) >= 0.19 else { return nil }
            pinching = true
        }
        // Rebase at the limits so reversing direction responds immediately.
        let raw = start.zoom + delta * 2.35
        if raw >= WindowOrbit.fillZoom - 0.18 { minimumZoom = 1 }
        let value = min(WindowOrbit.fillZoom, max(minimumZoom, raw))
        if raw != value { anchor = (filtered, value) }
        let snapped = value >= WindowOrbit.fillZoom - 0.18 ? WindowOrbit.fillZoom : abs(value - 1) < 0.12 ? 1 : value
        guard abs(snapped - zoom) >= 0.055 || (snapped != zoom && [0.65, 1, WindowOrbit.fillZoom].contains(snapped)) else { return nil }
        return .zoom(snapped)
    }
}
