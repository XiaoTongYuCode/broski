import BroskiPersona
import SwiftUI
import UniformTypeIdentifiers

/// Live rig controls, mirroring the original Rive inspector: one joystick driving head and body,
/// plus the eye and glow inputs.
struct TuningPanel: View {
    @Bindable var engine: PersonaEngine
    #if os(macOS)
    @AppStorage("wideToolPreviews") private var wideToolPreviews = true
    @AppStorage("displaySeconds") private var displaySeconds = 0
    #endif

    var body: some View {
        Form {
            Section("Joystick") {
                Joystick { point in
                    engine.attend(to: point, source: .joystick)
                } onRelease: {
                    engine.attend(to: nil, source: .joystick)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section("自动睡眠") {
                TextField("空闲秒数", value: Binding(
                    get: { engine.autoSleepSeconds },
                    set: { value in
                        engine.autoSleepSeconds = min(86400, max(0, value))
                        UserDefaults.standard.set(engine.autoSleepSeconds, forKey: "autoSleepSeconds")
                    }
                ), format: .number.grouping(.never))
                Text("默认 120 秒，0 表示关闭。聆听和任务进行期间保持清醒。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            #if os(macOS)
            Section("DSH 人物与窗口") {
                Toggle("本次允许本机控制人物和窗口", isOn: Bindable(engine.windows.displaySocket).enabled)
                if !engine.windows.displaySocket.status.isEmpty {
                    Text(engine.windows.displaySocket.status).font(.caption)
                }
                Toggle("宽屏工具预览", isOn: $wideToolPreviews)
                Text(engine.windows.previews.wide ? "读取和编辑片段、搜索网页各展示 1 秒。网页会自动联网。"
                     : "展开人物区域至至少 900 点且宽大于高，即可预览文件片段并自动访问搜索网页。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("默认展示秒数", value: $displaySeconds, format: .number.grouping(.never))
                    .onSubmit { displaySeconds = min(86400, max(0, displaySeconds)) }
                Text("0 秒保持打开。仅影响新建的 DSH 展示。开启后，本机同一用户的进程可读取窗口标题和布局、控制人物动作、外观及展示。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif

            Section("Tools") {
                Toggle("Glass background", isOn: Binding(
                    get: { engine.tuning.toolStyle == .circle },
                    set: { engine.tuning.toolStyle = $0 ? .circle : .icon }
                ))
                ToolIconControls(engine: engine)
                LabeledContent("Minimum stay") {
                    Text("\(engine.tuning.minimumToolStay, specifier: "%.1f") s")
                        .monospacedDigit()
                }
                Slider(value: $engine.tuning.minimumToolStay, in: 0...5, step: 0.1)
                    .accessibilityLabel("Minimum stay in seconds")
            }

            Section("Eyes") {
                slider("lEyeBlink", $engine.tuning.lEyeBlink)
                slider("rEyeBlink", $engine.tuning.rEyeBlink)
                slider("smileEyes", $engine.tuning.smileEyes)
            }

            Section("Glow") {
                slider("glow", $engine.tuning.glow)
                slider("glowWidth", $engine.tuning.glowWidth)
            }

            Section("Render") {
                slider("shading", $engine.tuning.shading)
                slider("perspective", $engine.tuning.perspective, in: 400...4000, scale: 1)
                slider("size", $engine.tuning.headSize, in: 0.7...1.3, scale: 100)
            }

            Section {
                Button("Reset", role: .destructive) {
                    engine.tuning = PersonaTuning()
                    engine.toolAppearance.removeAll()
                }
                .disabled(engine.tuning == PersonaTuning() && engine.toolAppearance.isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ name: String, _ value: Binding<Double>, in range: ClosedRange<Double> = 0...1,
                        scale: Double = 100) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.callout.monospaced())
                Spacer()
                Text("\(Int((value.wrappedValue * scale).rounded()))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Slider(value: value, in: range)
                .accessibilityLabel(name)
        }
    }
}

/// A square pad with a knob that springs back to centre on release, like the Rive joystick.
struct Joystick: View {
    var onChange: (SIMD2<Double>) -> Void
    var onRelease: () -> Void

    @State private var knob: CGPoint = .zero
    @State private var dragging = false
    private let size: CGFloat = 180

    var body: some View {
        let radius = size / 2
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.quaternary)
            Path { p in
                p.move(to: CGPoint(x: radius, y: 14)); p.addLine(to: CGPoint(x: radius, y: size - 14))
                p.move(to: CGPoint(x: 14, y: radius)); p.addLine(to: CGPoint(x: size - 14, y: radius))
            }
            .stroke(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            Circle()
                .fill(.tint)
                .frame(width: 26, height: 26)
                .shadow(color: .accentColor.opacity(0.5), radius: dragging ? 10 : 4)
                .scaleEffect(dragging ? 1.15 : 1)
                .offset(x: knob.x, y: knob.y)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let limit = radius - 16
                    let x = min(max(value.location.x - radius, -limit), limit)
                    let y = min(max(value.location.y - radius, -limit), limit)
                    dragging = true
                    knob = CGPoint(x: x, y: y)
                    onChange(SIMD2(Double(x / limit), Double(-y / limit)))
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.35, bounce: 0.3)) {
                        knob = .zero
                        dragging = false
                    }
                    onRelease()
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Look joystick")
        .accessibilityHint("Drag to point Broski's head")
    }
}

private struct ToolIconControls: View {
    let engine: PersonaEngine
    @Environment(\.colorScheme) private var scheme
    @State private var tool = DemoTool.search
    @State private var importing = false
    @State private var importError: String?

    private var appearance: ToolAppearance {
        engine.toolAppearance[tool.rawValue] ?? ToolAppearance()
    }

    var body: some View {
        Picker("Tool", selection: $tool) {
            ForEach(DemoTool.allCases, id: \.self) { item in
                Text(item.rawValue).tag(item)
            }
        }
        ColorPicker("Icon color", selection: Binding(
            get: { appearance.color ?? (scheme == .dark ? .white : .indigo) },
            set: { engine.toolAppearance[tool.rawValue, default: ToolAppearance()].color = $0 }
        ), supportsOpacity: false)
        HStack {
            (appearance.icon ?? Image(systemName: tool.symbol))
                .renderingMode(appearance.color == nil ? nil : .template)
                .resizable().scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundStyle(appearance.color ?? (scheme == .dark ? Color.white : .indigo))
            Button("Import SVG…") { importing = true }
            Menu {
                Button("Original color") {
                    engine.toolAppearance[tool.rawValue]?.color = nil
                }
                .disabled(appearance.color == nil)
                Button("Default icon") { engine.toolAppearance[tool.rawValue] = nil }
                    .disabled(appearance == ToolAppearance())
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .fixedSize()
            .accessibilityLabel("Restore icon or color")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.svg]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                #if os(macOS)
                guard let image = NSImage(data: data), image.isValid else { throw CocoaError(.fileReadCorruptFile) }
                let icon = Image(nsImage: image)
                #else
                guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                let icon = Image(uiImage: image)
                #endif
                engine.toolAppearance[tool.rawValue] = ToolAppearance(icon: icon)
            } catch {
                importError = error.localizedDescription
            }
        }
        .alert("Couldn’t open SVG", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }
}
