import SwiftUI

private struct Arrival: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(hidden ? -19 : 0), axis: (1, 0, 0), perspective: 0.48)
            .scaleEffect(hidden ? 0.74 : 1)
            .offset(y: hidden ? 94 : 0)
            .opacity(hidden ? 0 : 1)
    }
}

// Animate a transform only. Native previews keep their layout and playback.
private struct FloatMotion: ViewModifier {
    let id: UUID
    let enabled: Bool
    @Environment(\.scenePhase) private var phase
    @State private var hovering = false
    @State private var lift = 0.0

    func body(content: Content) -> some View {
        let moving = enabled && !hovering && phase == .active
        let duration = 2.4 + Double(id.uuid.0) / 200
        return content.offset(y: lift)
            .onHover { hovering = $0 }
            .task(id: moving) {
                guard moving else {
                    withAnimation(.easeOut(duration: 0.2)) { lift = 0 }
                    return
                }
                var target = id.uuid.1.isMultiple(of: 2) ? 2.4 : -2.4
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: duration)) { lift = target }
                    try? await Task.sleep(for: .seconds(duration))
                    target.negate()
                }
            }
    }
}

struct ToolWindowStage: View {
    let windows: ToolWindows
    let verticalBias: Double
    @Environment(\.accessibilityReduceMotion) private var calm
    @GestureState private var magnification = 1.0
    @GestureState private var drag = 0.0

    var body: some View {
        GeometryReader { geo in
            let top = max(geo.safeAreaInsets.top, 48)
            let size = CGSize(width: geo.size.width, height: max(1, geo.size.height - top))
            let items = windows.items
            let row = WindowOrbit(size: size, count: items.count, index: windows.index,
                                placement: windows.placement,
                                zoom: min(4, max(0.65, (windows.current?.zoom ?? 1) * magnification)))
            ZStack(alignment: .topLeading) {
                canvasColor.opacity(row.expansion).allowsHitTesting(false)
                ForEach(row.visible.map { ($0, items[$0]) }, id: \.1.id) { i, item in
                    let rect = row.frame(i) { items[$0].aspect }
                    let wing = row.wing(i)
                    let active = i == row.index
                    panel(item, selected: active, expanded: active && row.expanded)
                        .frame(width: rect.width, height: rect.height)
                        .rotation3DEffect(.degrees(-wing * 9), axis: (0, 1, 0), perspective: 0.36)
                        .brightness(wing == 0 ? 0 : -0.13)
                        .opacity(active ? 1 : 1 - row.expansion)
                        .allowsHitTesting(active || !row.expanded)
                        .accessibilityHidden(!active && row.expanded)
                        .modifier(FloatMotion(id: item.id, enabled: !item.isBrowser && !calm && row.expansion == 0))
                        .position(x: rect.midX + drag, y: rect.midY)
                        .zIndex(active ? 3 : wing == 0 ? 2 : 1)
                        .transition(calm ? .opacity : .modifier(active: Arrival(hidden: true), identity: Arrival(hidden: false)))
                }
                if windows.count > 0 {
                    controls(row)
                        .position(x: size.width / 2, y: size.height - 26)
                        .zIndex(4)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .offset(y: top)
            .animation(calm ? .easeOut(duration: 0.15) : .timingCurve(0.18, 0.78, 0.19, 1, duration: 0.61), value: windows.count)
            .animation(calm ? nil : .smooth(duration: 0.36), value: row.visible.map { items[$0].aspect })
            .animation(calm ? nil : .smooth(duration: 0.37), value: windows.selected)
            .animation(calm ? nil : .smooth(duration: 0.22), value: drag == 0)
            .animation(calm ? nil : .smooth(duration: 0.42), value: windows.placement)
            .animation(calm ? nil : .smooth(duration: 0.28), value: windows.current?.zoom)
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { windows.setZoom((windows.current?.zoom ?? 1) * $0.magnification) })
            .onChange(of: items.isEmpty ? nil : row.frame(row.index, aspect: { items[$0].aspect }), initial: true) { _, rect in
                let layout = PersonaLayout(size: geo.size, verticalBias: verticalBias)
                windows.look = rect.map { layout.lookTarget(for: CGPoint(x: $0.midX, y: top + $0.midY)) }
            }
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, transaction in
                transaction.animation = nil
                state = calm || abs(value.translation.width) <= abs(value.translation.height) ? 0 : max(-100, min(100, value.translation.width * 0.52))
            }
            .onEnded { value in
                let x = value.predictedEndTranslation.width
                if abs(x) > 46 && abs(x) > abs(value.translation.height) { windows.move(by: x < 0 ? 1 : -1) }
            }
    }

    private var canvasColor: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    private func panel(_ item: ToolWindow, selected: Bool, expanded: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 0 : 14, style: .continuous)
        return GeometryReader { bounds in
            let scale = min(1, max(1, bounds.size.width) / max(1, item.minimumReadingWidth))
            WindowContent(item: item, selected: selected)
                .id(item.displayInstance)
                .frame(width: bounds.size.width / scale, height: bounds.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .background(.regularMaterial)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(selected ? Color.cyan.opacity(0.48) : Color.primary.opacity(0.13),
                               lineWidth: expanded ? 0 : 1).allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(expanded ? 0 : 0.15), radius: 12, y: 6)
        .overlay {
            if !selected {
                Color.clear.contentShape(Rectangle()).onTapGesture { windows.select(item.id) }
                    .accessibilityLabel(item.title).accessibilityAddTraits(.isButton)
            }
        }
    }

    private func controls(_ row: WindowOrbit) -> some View {
        HStack(spacing: row.size.width < 380 ? 8 : 13) {
            Menu {
                if row.count == 1 {
                    ForEach(WindowPlacement.allCases, id: \.self) { place in
                        Button { windows.placement = place } label: {
                            if place == windows.placement { Label(place.rawValue, systemImage: "checkmark") }
                            else { Text(place.rawValue) }
                        }
                    }
                }
                ForEach(windows.items) { item in
                    Button(item.title) { windows.select(item.id) }
                }
                Divider()
                Button("Close all windows") { windows.closeAll() }
            } label: { Image(systemName: "rectangle.3.group") }
            .menuStyle(.borderlessButton).fixedSize().help("Windows")
            Button { windows.move(by: -1) } label: { Image(systemName: "chevron.left") }
                .disabled(row.count < 2).help("Previous window")
            Text("\(row.index + 1) / \(row.count)")
                .font(.callout.monospacedDigit()).frame(minWidth: 48, minHeight: 30)
                .contentShape(Rectangle()).gesture(swipe)
                .help("Swipe here to switch windows")
            Button { windows.move(by: 1) } label: { Image(systemName: "chevron.right") }
                .disabled(row.count < 2).help("Next window")
            Divider().frame(height: 15)
            Button { windows.setZoom(min(row.zoom, WindowOrbit.fillZoom) / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Shrink window")
            Button { windows.setZoom(row.zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(row.expanded).help("Enlarge window")
            Button { windows.setZoom(row.expanded ? 1 : WindowOrbit.fillZoom) } label: {
                Image(systemName: row.expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }.help(row.expanded ? "Restore window" : "Fill stage")
            if let item = windows.current, let end = item.expiresAt {
                Button {
                    try? windows.setLifetime(item, seconds: 0)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "pin")
                        if row.size.width >= 440 {
                            Text(end, style: .timer).monospacedDigit().fixedSize()
                        }
                    }
                }
                .help("保持打开，取消自动关闭")
                .accessibilityLabel("保持打开，取消自动关闭")
            }
            Button { if let id = windows.selected { windows.close(id) } } label: {
                Image(systemName: "xmark")
            }.help("Close window")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).frame(height: 40)
        .glassEffect(.regular, in: .capsule)
        #if os(macOS)
        .background { if row.count > 1 { TrackpadSwitch(windows: windows) } }
        #endif
    }
}

#if os(macOS)
/// Only consume horizontal trackpad gestures over the bottom controls.
private struct TrackpadSwitch: NSViewRepresentable {
    let windows: ToolWindows
    func makeNSView(context: Context) -> Strip { Strip(windows: windows) }
    func updateNSView(_ view: Strip, context: Context) {}

    final class Strip: NSView {
        let windows: ToolWindows
        var distance = 0.0
        var switched = false
        var beganOnControls = false
        init(windows: ToolWindows) { self.windows = windows; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                if event.phase.contains(.began) {
                    self.distance = 0
                    self.switched = false
                    self.beganOnControls = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                }
                guard self.beganOnControls, !event.phase.isEmpty || !event.momentumPhase.isEmpty,
                      abs(event.scrollingDeltaX) > 1.5 * abs(event.scrollingDeltaY) else { return event }
                self.page(event)
                return nil
            }
        }
        private func page(_ event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            guard !switched, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
            distance += event.scrollingDeltaX
            if abs(distance) >= 28 {
                windows.move(by: distance < 0 ? 1 : -1)
                switched = true
            }
        }
    }
}
#endif
