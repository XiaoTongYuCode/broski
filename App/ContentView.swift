import BroskiPersona
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let engine: PersonaEngine
    let voice: VoiceAttention
    #if os(macOS)
    @AppStorage("wideToolPreviews") private var wideToolPreviews = true
    @AppStorage("displaySeconds") private var displaySeconds = 0
    #endif
    @State private var showingTranscript = false
    @State private var composing: DisplayKind?
    @State private var choosingFiles = false
    @State private var enteringURL = false
    @State private var address = ""
    @State private var fileError: String?
    @State private var face: FaceAttention
    #if os(macOS)
    @State private var inputMonitor: Any?
    @State private var showTuning = true
    #else
    @State private var showTuning = false
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    /// "light", "dark", or "" to follow the system.
    @AppStorage("appearance") private var appearance = ""

    init(engine: PersonaEngine, voice: VoiceAttention) {
        self.voice = voice
        self.engine = engine
        _face = State(initialValue: FaceAttention(engine: engine))
    }

    var body: some View {
        #if os(macOS)
        // Mac: actions in the sidebar, Broski centre stage, head controls in the inspector.
        NavigationSplitView {
            GestureSidebar(engine: engine)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            // Toolbar on the detail column so its principal items centre over Broski.
            stage
                .toolbar { toolbar }
        }
        // On the split view (not the detail) so the inspector is a full-height trailing column.
        .inspector(isPresented: $showTuning) {
            TuningPanel(engine: engine)
                .scrollContentBackground(.hidden)
                .background {
                    Color(nsColor: .windowBackgroundColor)
                        .overlay { Color.primary.opacity(0.075) }
                        .overlay(alignment: .leading) { Divider() }
                        .ignoresSafeArea(.container, edges: .top)
                }
                .inspectorColumnWidth(min: 288, ideal: 324, max: 400)
        }
        .onChange(of: engine.windows.displaySocket.enabled, initial: true) { _, enabled in
            if enabled { engine.windows.displaySocket.start(engine) }
            else { engine.windows.displaySocket.stop(); engine.windows.codex.disconnect(); engine.windows.previews.clear(); engine.conversation.disconnect() }
        }
        .onChange(of: wideToolPreviews, initial: true) { _, enabled in
            engine.windows.previews.enabled = enabled
        }
        .onAppear {
            guard inputMonitor == nil else { return }
            inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .magnify]) { event in
                MainActor.assumeIsolated {
                    if event.type == .scrollWheel || event.type == .magnify { engine.interact() }
                    else { engine.noteInput() }
                }
                return event
            }
        }
        .onDisappear {
            if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
            inputMonitor = nil
        }
        .onChange(of: displaySeconds, initial: true) { _, seconds in
            engine.windows.defaultDisplaySeconds = min(86400, max(0, seconds))
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .navigationTitle("")
        .focusedSceneValue(\.windowActions, WindowActions(
            files: { choosingFiles = true },
            website: { address = ""; enteringURL = true },
            references: showReferences))
        .preferredColorScheme(preferredScheme)
        .task { await playLaunchGesture() }
        #else
        NavigationStack {
            stage
                .safeAreaInset(edge: .bottom) {
                    GestureBar(engine: engine)
                }
                .toolbar { toolbar }
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
                .inspector(isPresented: $showTuning) {
                    TuningPanel(engine: engine)
                        .inspectorColumnWidth(min: 288, ideal: 324, max: 400)
                        .presentationDetents([.medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
        }
        .preferredColorScheme(preferredScheme)
        .task { await playLaunchGesture() }
        #endif
    }

    private var stage: some View {
        PersonaView(engine: engine, verticalBias: 0.01)
            .ignoresSafeArea(.container, edges: .vertical)
            .onChange(of: scenePhase, initial: true) { _, phase in face.setActive(phase == .active) }
            .onDisappear { face.setActive(false) }
            .onChange(of: voice.isOn || voice.finishing, initial: true) { _, active in engine.listening = active }
            .onChange(of: appearance, initial: true) { _, value in engine.appearance = value }
            .onChange(of: engine.appearance) { _, value in appearance = value }
            .onChange(of: engine.tuning) { _, _ in engine.interact() }
            .task {
                while !Task.isCancelled {
                    engine.checkIdle()
                    voice.checkConversation()
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                }
            }
            .onAppear { face.setActive(scenePhase == .active) }
            .overlay(alignment: .bottom) {
                LiveSpeechLine(voice: voice)
                    .padding(.horizontal, 24)
                    .padding(.bottom, engine.windows.count > 0 ? 48 : 26)
                    .allowsHitTesting(false)
            }
            .sheet(isPresented: $showingTranscript) { transcriptPanel }
            .sheet(item: $composing) { DisplayComposer(windows: engine.windows, initial: $0) }
            .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() { engine.windows.openFile(url) }
                } catch { fileError = error.localizedDescription }
            }
            .alert("Open website", isPresented: $enteringURL) {
                TextField("https://", text: $address)
                Button("Open") {
                    if let url = ToolWindows.webURL(address) { engine.windows.openWeb(url) }
                }.disabled(ToolWindows.webURL(address) == nil)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Cannot open file", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
                Button("OK") { fileError = nil }
            } message: { Text(fileError ?? "") }
            .overlay(alignment: .top) {
                StatusPill(engine: engine, face: face, voice: voice)
                    .allowsHitTesting(false)
                    .padding(.top, 8)
            }
    }

    /// Debug hook: `-BroskiGesture smile` on launch plays a gesture after a beat (handy for previews
    /// and screenshots).
    private func playLaunchGesture() async {
        guard let name = UserDefaults.standard.string(forKey: "BroskiGesture") else { return }
        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        #if DEBUG
        if name == "stress" {
            await ToolDemo.stress(on: engine)
            return
        }
        #endif
        if let demo = ToolDemo(rawValue: name) {
            demo.run(on: engine)
        } else if let gesture = PersonaGesture(rawValue: name) {
            engine.perform(gesture)
        }
    }

    private var preferredScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(macOS)
        // Appearance and eye contact sit in the middle of the toolbar.
        ToolbarItemGroup(placement: .principal) {
            appearanceButton
            eyeContactButton
            listeningButton
            windowMenu
        }
        ToolbarItem(placement: .primaryAction) { tuneButton }
        #else
        ToolbarItem(placement: .topBarLeading) { appearanceButton }
        ToolbarItemGroup(placement: .primaryAction) {
            eyeContactButton
            listeningButton
            windowMenu
            tuneButton
        }
        #endif
    }

    private var windowMenu: some View {
        Menu {
            Button { showingTranscript = true } label: { Label("转写草稿", systemImage: "text.alignleft") }
            Button { composing = .markdown } label: { Label("新建展示…", systemImage: "plus.rectangle") }
            Button { composing = .map } label: { Label("查地图或位置…", systemImage: "map") }
            Button { composing = .weather } label: { Label("查天气…", systemImage: "cloud.sun") }
            Button { DisplayComposer.showcase(engine.windows) } label: { Label("体验多窗口 · 上海", systemImage: "rectangle.3.group") }
            Divider()
            Button { choosingFiles = true } label: { Label("Open files…", systemImage: "folder") }
            Button { address = ""; enteringURL = true } label: { Label("Open website…", systemImage: "globe") }
            Button { showReferences() } label: { Label("Mercy references", systemImage: "film.stack") }
            Divider()
            Picker("Window position", selection: Bindable(engine.windows).placement) {
                ForEach(WindowPlacement.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if engine.windows.count > 0 {
                Divider()
                Button("Previous window") { engine.windows.move(by: -1) }
                Button("Next window") { engine.windows.move(by: 1) }
                Button("Restore size") { engine.windows.setZoom(1) }
                Button("Close all windows") { engine.windows.closeAll() }
            }
        } label: { Label("Content windows", systemImage: "rectangle.stack.badge.plus") }
        .help("新建展示、打开文件或网页、查询地图和天气")
    }

    private func showReferences() {
        let windows = engine.windows
        windows.openWeb(URL(string: "https://dimensionstudio.co/work/mercy/")!)
        let notes = windows.openMarkdown("""
        # Mercy
        2026  ·  Directed by Timur Bekmambetov

        ## Motion design
        Dimension used camera movement to guide attention between the judge, the evidence and the courtroom.

        ## Editing
        Austin Keeling and Lam T. Nguyen describe how they kept simultaneous feeds consistent as the focus moved between screens.
        """, title: "Mercy · Production notes")
        windows.openWeb(URL(string: "https://www.rogerebert.com/interviews/mercy-editors-interview")!)
        windows.select(notes)
    }

    private var appearanceButton: some View {
        Button {
            appearance = colorScheme == .dark ? "light" : "dark"
        } label: {
            Label(colorScheme == .dark ? "Light mode" : "Dark mode",
                  systemImage: colorScheme == .dark ? "sun.max" : "moon")
                .contentTransition(.symbolEffect(.replace))
        }
        .help("Switch between light and dark")
    }

    private var eyeContactButton: some View {
        Button {
            face.toggle()
        } label: {
            Label(face.isOn ? "关闭眼神追踪和隔空手势" : "开启眼神追踪和隔空手势",
                  systemImage: face.isOn ? "eye.fill" : "eye")
                .foregroundStyle(face.isOn ? Color.accentColor : Color.primary)
        }
        .accessibilityValue(face.isOn ? "On" : "Off")
        .help("眼神追踪和隔空手势 · 左右划切换窗口，拇指和食指开合缩放。仅在本机识别。")
    }

    private var listeningButton: some View {
        Button {
            if voice.dictating {
                voice.finishDictation()
            } else if voice.isOn {
                voice.stop()
            } else {
                voice.startDictation()
            }
        } label: {
            Label(listeningLabel, systemImage: "ear")
                .foregroundStyle(voice.isOn ? Color.accentColor : Color.primary)
        }
        .disabled(voice.finishing || engine.conversation.sending)
        .accessibilityValue(voice.dictating ? transcriptStatus : (voice.isOn ? "仅响应音量" : "已关闭"))
        .help(voice.isOn ? listeningLabel : "本机转写普通话。可手动发送，或右键开启 DSH 连续对话。")
        .keyboardShortcut("m", modifiers: [.command, .shift])
        .contextMenu {
            #if os(macOS)
            Button("连续对话 · 停顿后自动发送到 DSH", systemImage: "waveform.and.mic") {
                voice.startDictation()
                voice.setContinuous(true)
            }.disabled(voice.isOn || voice.finishing || !engine.conversation.online || engine.conversation.sending)
            #endif
            Button("转写草稿") { showingTranscript = true }
            #if os(macOS)
            Button("发送到 DSH") { voice.sendDraft() }
                .disabled(!engine.conversation.online || engine.conversation.sending || voice.finishing || voice.transcript.isEmpty)
            if engine.conversation.busy {
                Button("中断回复") { engine.conversation.interrupt() }
            }
            #endif
            Button("仅响应音量", systemImage: "waveform") { voice.toggle() }
                .disabled(voice.isOn || voice.finishing)
        }
    }

    private var listeningLabel: String {
        if voice.finishing { return "正在整理文字…" }
        if voice.dictating { return voice.status == .starting ? "取消转写" : "结束转写" }
        return voice.isOn ? "停止聆听" : "聆听并转写"
    }

    private var transcriptPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("转写草稿").font(.headline)
                Spacer()
                Button("关闭") { showingTranscript = false }.keyboardShortcut(.cancelAction)
            }
            if voice.dictating {
                Text(voice.transcript).lineLimit(6).textSelection(.enabled)
            } else {
                TextField("可编辑或复制转写文字", text: Bindable(voice).transcript, axis: .vertical)
                    .lineLimit(3...8)
            }
            HStack {
                Button("清空") { voice.transcript = "" }.disabled(voice.dictating || voice.transcript.isEmpty)
                Button("展示") {
                    engine.windows.openContent(.text, value: voice.transcript, title: "语音转写")
                    showingTranscript = false
                }.disabled(voice.transcript.isEmpty)
                Spacer()
                #if os(macOS)
                Button("发送到 DSH") { voice.sendDraft() }
                    .disabled(!engine.conversation.online || engine.conversation.sending || voice.finishing || voice.transcript.isEmpty)
                #endif
            }
            #if os(macOS)
            Text(engine.conversation.online ? engine.conversation.status : "未连接 DSH，草稿保留在本机。")
                .font(.caption).foregroundStyle(.secondary)
            #endif
        }
        .padding(20)
        .frame(idealWidth: 420)
        .presentationDetents([.medium])
    }

    private var transcriptStatus: String {
        if voice.finishing { return "正在整理文字…" }
        if voice.dictating {
            return voice.status == .starting ? "准备普通话识别 · 首次可能下载模型" : "正在转写 · 本机"
        }
        return "本机草稿"
    }

    private var tuneButton: some View {
        Button {
            showTuning.toggle()
        } label: {
            #if os(macOS)
            Label(showTuning ? "Hide controls" : "Show controls", systemImage: "sidebar.trailing")
            #else
            Label("Controls", systemImage: "slider.horizontal.3")
            #endif
        }
        .help("Show or hide head controls")
    }
}

private struct LiveSpeechLine: View {
    let voice: VoiceAttention
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let text = voice.liveText
        Group {
            if !text.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "waveform").accessibilityHidden(true)
                    Text(verbatim: String(text.suffix(160)))
                        .lineLimit(1).truncationMode(.head)
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .shadow(color: scheme == .dark ? .black : .white, radius: 2)
                .frame(maxWidth: 680)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: text.isEmpty)
    }
}

/// Small, transient status: what Broski is paying attention to.
private struct StatusPill: View {
    let engine: PersonaEngine
    let face: FaceAttention
    let voice: VoiceAttention

    var body: some View {
        if let text {
            Label(text.0, systemImage: text.1)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private var text: (String, String)? {
        switch voice.status {
        case .denied: return ("请在系统隐私设置中允许 Broski 使用麦克风", "mic.slash")
        case .unavailable: return (voice.dictationError ?? "请检查麦克风输入", "mic.slash")
        case .starting: return nil
        case .listening, .off: break
        }
        if let error = voice.dictationError { return (error, "mic.slash") }
        if face.isOn && engine.windows.count > 0 {
            if let feedback = face.handFeedback { return (feedback, "hand.raised.fill") }
            if face.seesHand { return ("左右划切换，双指开合缩放", "hand.raised.fill") }
        }
        switch face.status {
        case .denied: return ("Camera access is off in Settings", "video.slash")
        case .unavailable: return ("No camera available", "video.slash")
        case .starting: return ("正在启动摄像头…", "eye")
        case .watching: return ("请面向摄像头", "eye")
        case .sawYou: return ("眼神追踪中", "eye.fill")
        case .off: break
        }
        if engine.isAsleep { return ("Sleeping — tap to wake", "moon.zzz") }
        return nil
    }
}
