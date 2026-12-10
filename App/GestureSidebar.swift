#if os(macOS)
import BroskiPersona
import SwiftUI

/// Mac sidebar: every prebuilt action, grouped, with its keyboard shortcut.
struct GestureSidebar: View {
    let engine: PersonaEngine

    private let groups: [(String, [PersonaGesture])] = [
        ("眼部", [.blink, .doubleBlink, .winkLeft, .winkRight, .squint]),
        ("表情", [.smile, .surprised, .think, .listen]),
        ("头部", [.tilt, .nod, .shake, .lookAround]),
        ("状态", [.sleep]),
    ]

    var body: some View {
        List {
            Section("工具演示") {
                ToolDemoButtons(engine: engine)
                    .buttonStyle(.plain)
            }
            ForEach(groups, id: \.0) { title, gestures in
                Section(title) {
                    ForEach(gestures) { gesture in
                        Button {
                            engine.perform(gesture)
                        } label: {
                            HStack {
                                Label(gesture == .sleep && engine.isAsleep ? "唤醒" : gesture.title,
                                      systemImage: gesture.systemImage)
                                Spacer()
                                Text(String(gesture.shortcut.character).uppercased())
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 19)
                                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(gesture.title) (\(String(gesture.shortcut.character).uppercased()))")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .font(.system(size: 14))
        .environment(\.defaultMinListRowHeight, 32)
    }
}
#endif
