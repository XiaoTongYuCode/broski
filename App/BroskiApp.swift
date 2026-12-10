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
            Button("打开文件…") { windows?.files() }.keyboardShortcut("o")
            Button("打开网页…") { windows?.website() }.keyboardShortcut("l")
            Button("参考窗口") { windows?.references() }.keyboardShortcut("4", modifiers: [.command, .option])
            Divider()
            Button("上一个展示窗口") { engine.windows.move(by: -1) }.keyboardShortcut("[")
            Button("下一个展示窗口") { engine.windows.move(by: 1) }.keyboardShortcut("]")
            Button("恢复窗口大小") { engine.windows.setZoom(1) }.keyboardShortcut("0")
        }
        CommandMenu("Broski") {
            Button("单个工具") { ToolDemo.single.run(on: engine) }
                .keyboardShortcut("1", modifiers: [])
            Button("并行工具") { ToolDemo.parallel.run(on: engine) }
                .keyboardShortcut("3", modifiers: [])
            Button("九个工具") { ToolDemo.stacked.run(on: engine) }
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
