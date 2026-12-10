import BroskiPersona
import SwiftUI

@main
struct BroskiApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var engine: PersonaEngine
    @State private var voice: VoiceAttention

    init() {
        let engine = PersonaEngine()
        if let seconds = UserDefaults.standard.object(forKey: "autoSleepSeconds") as? Int {
            engine.autoSleepSeconds = min(86400, max(0, seconds))
        }
        _engine = State(initialValue: engine)
        _voice = State(initialValue: VoiceAttention(engine: engine))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(engine: engine, voice: voice)
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { voice.stop() }
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands { GestureCommands(engine: engine) }
        #endif
    }
}

#if os(macOS)
struct WindowActions {
    let files: () -> Void
    let website: () -> Void
    let references: () -> Void
}

extension FocusedValues {
    @Entry var windowActions: WindowActions?
}

/// Every gesture in the menu bar, with a single-key shortcut.
struct GestureCommands: Commands {
    @FocusedValue(\.windowActions) private var windows
    let engine: PersonaEngine

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open files…") { windows?.files() }.keyboardShortcut("o")
            Button("Open website…") { windows?.website() }.keyboardShortcut("l")
            Button("Mercy references") { windows?.references() }.keyboardShortcut("4", modifiers: [.command, .option])
            Divider()
            Button("Previous content window") { engine.windows.move(by: -1) }.keyboardShortcut("[")
            Button("Next content window") { engine.windows.move(by: 1) }.keyboardShortcut("]")
            Button("Restore window size") { engine.windows.setZoom(1) }.keyboardShortcut("0")
        }
        CommandMenu("Broski") {
            Button("Single tool") { ToolDemo.single.run(on: engine) }
                .keyboardShortcut("1", modifiers: [])
            Button("Parallel tools") { ToolDemo.parallel.run(on: engine) }
                .keyboardShortcut("3", modifiers: [])
            Button("Nine tools") { ToolDemo.stacked.run(on: engine) }
                .keyboardShortcut("9", modifiers: [])
            Divider()
            ForEach(PersonaGesture.allCases) { gesture in
                Button(gesture.title) { engine.perform(gesture) }
                    .keyboardShortcut(gesture.shortcut, modifiers: [])
            }
        }
    }
}
#endif

extension PersonaGesture {
    var shortcut: KeyEquivalent {
        switch self {
        case .blink: "b"
        case .doubleBlink: "d"
        case .winkLeft: "q"
        case .winkRight: "w"
        case .smile: "s"
        case .tilt: "t"
        case .nod: "n"
        case .shake: "h"
        case .lookAround: "l"
        case .surprised: "o"
        case .squint: "x"
        case .think: "k"
        case .listen: "e"
        case .sleep: "z"
        }
    }
}
