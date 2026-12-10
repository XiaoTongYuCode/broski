import BroskiPersona
import SwiftUI
import UniformTypeIdentifiers

/// Live rig controls, mirroring the original Rive inspector: one joystick driving head and body,
/// plus the eye and glow inputs.
struct TuningPanel: View {
    @Bindable var engine: PersonaEngine
    #if os(macOS)
    @AppStorage(CaptionPosition.preferenceKey) private var captionPosition: CaptionPosition = .right
    @AppStorage("wideToolPreviews") private var wideToolPreviews = true
    @AppStorage("displaySeconds") private var displaySeconds = 0
    #endif

    var body: some View {
        Form {
            #if os(macOS)
            Section("回复字幕") {
                VStack(alignment: .leading, spacing: 9) {
                    Picker("字幕位置", selection: $captionPosition) {
                        Text("左侧").tag(CaptionPosition.left)
                        Text("下方").tag(CaptionPosition.bottom)
                        Text("右侧").tag(CaptionPosition.right)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    hint("显示最近 \(captionPosition.lineCount) 行，每行停留 60 秒。")
                }.padding(.vertical, 4)
            }

            Section("Codex 操作预览") {
                ForEach(CodexSurface.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(kind.title)
                            Spacer()
                            Button("固定共享…") { engine.windows.codex.choose(kind) }
                            if engine.windows.codex.selected(kind) {
                                Button("移除") { engine.windows.codex.remove(kind) }
                            }
                        }
                        hint(engine.windows.codex.status(kind)).lineLimit(2)
                    }
                }
                Toggle("允许显示工具返回的截图", isOn: Bindable(engine.windows.codex).screenshots)
                hint("只看实际操作画面时，开启截图并留空共享窗口。截图由工具返回，可能有延迟。固定共享可实时查看指定窗口，不跟随操作目标。重启后需重新设置。")
                if !engine.windows.codex.message.isEmpty { hint(engine.windows.codex.message) }
            }.disabled(!engine.windows.displaySocket.enabled)

            Section("人物与窗口") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("允许本机 Agent 控制", isOn: Bindable(engine.windows.displaySocket).enabled)
                    if !engine.windows.displaySocket.status.isEmpty {
                        Label(engine.windows.displaySocket.status, systemImage: "desktopcomputer")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    hint("同一账户下的程序可读取窗口信息、控制人物和展示内容。")
                }.padding(.vertical, 3)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("宽屏预览", isOn: $wideToolPreviews)
                    hint("横向舞台宽度达到 900 点时，短暂展示文件片段和搜索结果。网页会自动联网。")
                }.padding(.vertical, 3)
                VStack(alignment: .leading, spacing: 6) {
                    TextField("窗口停留时间（秒）", value: $displaySeconds, format: .number.grouping(.never))
                        .onSubmit { displaySeconds = min(86400, max(0, displaySeconds)) }
                    hint("仅对新窗口生效。填 0 可一直保留。")
                }.padding(.vertical, 3)
            }
            #endif

            Section("自动睡眠") {
                TextField("空闲时间（秒）", value: Binding(
                    get: { engine.autoSleepSeconds },
                    set: { value in
                        engine.autoSleepSeconds = min(86400, max(0, value))
                        UserDefaults.standard.set(engine.autoSleepSeconds, forKey: "autoSleepSeconds")
                    }
                ), format: .number.grouping(.never))
                hint("填 0 可关闭自动睡眠。聆听或执行任务时保持清醒。")
            }

            Section("视线方向") {
                Joystick { point in
                    engine.attend(to: point, source: .joystick)
                } onRelease: {
                    engine.attend(to: nil, source: .joystick)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section("工具图标") {
                Toggle("毛玻璃背景", isOn: Binding(
                    get: { engine.tuning.toolStyle == .circle },
                    set: { engine.tuning.toolStyle = $0 ? .circle : .icon }
                ))
                ToolIconControls(engine: engine)
                LabeledContent("最短停留时间") {
                    Text("\(engine.tuning.minimumToolStay, specifier: "%.1f") s")
                        .monospacedDigit()
                }
                Slider(value: $engine.tuning.minimumToolStay, in: 0...5, step: 0.1)
                    .accessibilityLabel("最短停留秒数")
            }

            Section("眼部") {
                slider("左眼闭合", $engine.tuning.lEyeBlink)
                slider("右眼闭合", $engine.tuning.rEyeBlink)
                slider("笑眼", $engine.tuning.smileEyes)
            }

            Section("光晕") {
                slider("亮度", $engine.tuning.glow)
                slider("范围", $engine.tuning.glowWidth)
            }

            Section("人物外观") {
                slider("阴影", $engine.tuning.shading)
                slider("透视", $engine.tuning.perspective, in: 400...4000, scale: 1)
                slider("头部大小", $engine.tuning.headSize, in: 0.7...1.3, scale: 100)
            }

            Section {
                Button("重置外观", role: .destructive) {
                    engine.tuning = PersonaTuning()
                    engine.toolAppearance.removeAll()
                }
                .disabled(engine.tuning == PersonaTuning() && engine.toolAppearance.isEmpty)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .font(.system(size: 14, weight: .regular))
        .environment(\.defaultMinListRowHeight, 36)
        #endif
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func slider(_ name: String, _ value: Binding<Double>, in range: ClosedRange<Double> = 0...1,
                        scale: Double = 100) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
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
    private let size: CGFloat = 144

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
        Picker("工具", selection: $tool) {
            ForEach(DemoTool.allCases, id: \.self) { item in
                Text(item == .search ? "搜索" : item == .files ? "文件" : "日历").tag(item)
            }
        }
        ColorPicker("图标颜色", selection: Binding(
            get: { appearance.color ?? (scheme == .dark ? .white : .indigo) },
            set: { engine.toolAppearance[tool.rawValue, default: ToolAppearance()].color = $0 }
        ), supportsOpacity: false)
        HStack {
            (appearance.icon ?? Image(systemName: tool.symbol))
                .renderingMode(appearance.color == nil ? nil : .template)
                .resizable().scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundStyle(appearance.color ?? (scheme == .dark ? Color.white : .indigo))
            Button("导入 SVG…") { importing = true }
            Menu {
                Button("恢复原色") {
                    engine.toolAppearance[tool.rawValue]?.color = nil
                }
                .disabled(appearance.color == nil)
                Button("恢复默认图标") { engine.toolAppearance[tool.rawValue] = nil }
                    .disabled(appearance == ToolAppearance())
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .fixedSize()
            .accessibilityLabel("恢复图标或颜色")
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
        .alert("无法打开 SVG", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button("好") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }
}
