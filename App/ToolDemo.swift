import BroskiPersona
import SwiftUI

enum DemoTool: String, CaseIterable {
    case search = "Search"
    case files = "Files"
    case calendar = "Calendar"

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .files: "folder"
        case .calendar: "calendar"
        }
    }
}

/// Simulate independent completions using the same start/end API as a tool host.
enum ToolDemo: String {
    case single, parallel, stacked

    #if DEBUG
    /// Launch with -BroskiGesture stress to exercise a burst and batched cleanup.
    @MainActor
    static func stress(on engine: PersonaEngine) async {
        let icons = DemoTool.allCases.map { ($0.rawValue, Image(systemName: $0.symbol)) }
        let clock = ContinuousClock()
        let start = clock.now
        let ids = (0..<1000).map { index in
            let (name, icon) = icons[index % icons.count]
            return engine.beginTool(name, icon: icon)
        }
        // Sample main-actor scheduling through arrival, rest and departure.
        // This measures responsiveness independently of display refresh rate.
        let creation = start.duration(to: clock.now)
        var previous = start
        var intervals: [Duration] = []
        var ended = false
        while !Task.isCancelled && clock.now < start + .seconds(8) {
            if !ended && clock.now >= start + .seconds(5) {
                for id in ids { engine.endTool(id) }
                ended = true
            }
            try? await Task.sleep(for: .milliseconds(16))
            let now = clock.now
            intervals.append(previous.duration(to: now))
            previous = now
        }
        if !ended { for id in ids { engine.endTool(id) } }
        intervals.sort()
        guard let worst = intervals.last else { return }
        let p95 = intervals[intervals.count * 95 / 100]
        let report = "Broski stress 1000, creation \(creation), main actor interval p95 \(p95), max \(worst), attention \(engine.attention)\n"
        FileHandle.standardError.write(Data(report.utf8))
    }
    #endif

    @MainActor
    func run(on engine: PersonaEngine) {
        let examples = DemoTool.allCases
        let count = self == .single ? 1 : (self == .parallel ? 3 : 9)
        for index in 0..<count {
            let example = examples[index % examples.count]
            let id = engine.beginTool(example.rawValue, icon: Image(systemName: example.symbol))
            // The short demo finishes in flight so the minimum stay is easy to preview.
            let duration = self == .single ? 0.45 : 3.6 + Double(count - 1 - index) * 0.75
            Task {
                try? await Task.sleep(for: .seconds(duration))
                engine.endTool(id)
            }
        }
    }
}

struct ToolDemoButtons: View {
    let engine: PersonaEngine

    var body: some View {
        Button { ToolDemo.single.run(on: engine) } label: {
            Label("Single tool", systemImage: "magnifyingglass")
        }
        Button { ToolDemo.parallel.run(on: engine) } label: {
            Label("Parallel tools", systemImage: "square.stack.3d.up")
        }
        Button { ToolDemo.stacked.run(on: engine) } label: {
            Label("Nine tools", systemImage: "square.grid.3x3")
        }
    }
}
