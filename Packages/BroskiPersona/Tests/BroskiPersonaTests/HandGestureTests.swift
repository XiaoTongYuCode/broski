import Testing
@testable import BroskiPersona

struct HandGestureTests {
    private func sample(_ x: Double, _ t: Double, y: Double = 0.4, gap: Double? = nil) -> HandSample {
        HandSample(palm: SIMD2(x, y), gap: gap, time: t)
    }

    @Test func flickAndReturnSwitchOnlyOnce() {
        var g = HandGestures()
        let xs = [0.6, 0.55, 0.49, 0.41, 0.52, 0.61]
        let actions = xs.enumerated().compactMap { i, x in
            g.update(sample(x, Double(i) * 0.07), zoom: 1)
        }
        #expect(actions == [.move(1)])
        let reverse = [0.3, 0.35, 0.41, 0.47].enumerated().compactMap { i, x in
            g.update(sample(x, 1 + Double(i) * 0.12), zoom: 1)
        }
        #expect(reverse == [.move(-1)])
    }

    @Test func verticalMotionNoiseAndLostTrackingAreIgnored() {
        var g = HandGestures()
        for i in 0..<12 {
            let jitter = i.isMultiple(of: 2) ? 0.015 : -0.015
            let point = sample(0.5 + jitter, Double(i) * 0.07, y: 0.1 + Double(i) * 0.03, gap: 0.4 + jitter)
            #expect(g.update(point, zoom: 1) == nil)
        }
        #expect(g.update(nil, zoom: 1) == nil)
        #expect(g.update(sample(0.8, 2, gap: 1.2), zoom: 1) == nil)
    }

    @Test func spreadFillsPinchRestoresAndNewPinchShrinks() {
        var g = HandGestures()
        var zoom = 1.0
        func feed(_ gaps: [Double], at time: Double) {
            for (i, gap) in gaps.enumerated() {
                let point = sample(0.5, time + Double(i) * 0.07, gap: gap)
                if case .zoom(let value) = g.update(point, zoom: zoom) { zoom = value }
            }
        }
        feed([0.05, 0.12, 0.33, 0.55, 0.84, 1, 1], at: 0)
        #expect(zoom == WindowOrbit.fillZoom)
        feed([0.9, 0.7, 0.45, 0.2, 0.06, 0.05], at: 0.5)
        #expect(zoom == 1)
        feed([1, 0.8, 0.5, 0.2], at: 2)
        #expect(zoom == 0.65)
    }
}
