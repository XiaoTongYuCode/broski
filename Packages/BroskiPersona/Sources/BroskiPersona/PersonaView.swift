import MetalKit
import SwiftUI

/// Broski: a 3D head on a 2D body. Drop it into any SwiftUI layout on iPhone, iPad or Mac.
///
/// ```swift
/// @State var broski = PersonaEngine()
/// PersonaView(engine: broski)
/// Button("Wink") { broski.perform(.winkRight) }
/// ```
///
/// The view follows the system appearance (white canvas in light mode, black in dark mode).
/// With `interactive` on, Broski watches your pointer or finger, and reacts to taps:
/// tap the head for a playful reaction, tap elsewhere to make it look there, double-tap to wink.
public struct PersonaView: View {
    let engine: PersonaEngine
    var interactive: Bool
    var verticalBias: Double

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(engine: PersonaEngine, interactive: Bool = true, verticalBias: Double = 0) {
        self.engine = engine
        self.interactive = interactive
        self.verticalBias = verticalBias
    }

    public var body: some View {
        GeometryReader { geo in
            MetalPersona(engine: engine, dark: colorScheme == .dark, verticalBias: verticalBias)
                .overlay {
                    ToolOverlay(engine: engine, layout: PersonaLayout(size: geo.size, verticalBias: verticalBias))
                        .allowsHitTesting(false)
                }
                .task(id: geo.size) {
                    // Coalesce expensive repacking during continuous window drags.
                    if engine.tools.displayed.count > 16 {
                        do { try await Task.sleep(for: .milliseconds(80)) }
                        catch { return }
                    }
                    engine.tools.resize(to: ToolArea(PersonaLayout(size: geo.size)))
                }
                .clipped()
                .contentShape(Rectangle())
                .modifier(PersonaInteractions(engine: engine, size: geo.size, verticalBias: verticalBias, enabled: interactive))
        }
        .background(colorScheme == .dark ? Color.black : Color.white)
        .onAppear { engine.calm = reduceMotion }
        .onChange(of: reduceMotion) { _, calm in engine.calm = calm }
        .accessibilityElement()
        .accessibilityLabel("Broski")
        .accessibilityValue(engine.isAsleep ? "Asleep" : "Awake")
        .accessibilityAddTraits(.isImage)
        .accessibilityActions {
            ForEach(PersonaGesture.allCases) { g in
                Button(g.title) { engine.perform(g) }
            }
        }
        #if os(macOS)
        .overlay { ReplyCaptions(engine: engine, bias: verticalBias) }
        #endif
        .overlay { ToolWindowStage(windows: engine.windows, verticalBias: verticalBias) }
        #if os(macOS)
        .overlay { ToolPreviewStage(previews: engine.windows.previews) }
        .overlay { CodexPreviewStage(preview: engine.windows.codex) }
        #endif
    }
}

private struct PersonaInteractions: ViewModifier {
    let engine: PersonaEngine
    let size: CGSize
    let verticalBias: Double
    let enabled: Bool

    private var layout: PersonaLayout {
        PersonaLayout(size: size, verticalBias: verticalBias, arrival: engine.pose.arrival)
    }

    func body(content: Content) -> some View {
        if enabled {
            content
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let point): engine.attend(to: layout.lookTarget(for: point), source: .pointer)
                    case .ended: engine.attend(to: nil, source: .pointer)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .local)
                        .onChanged { engine.attend(to: layout.lookTarget(for: $0.location), source: .pointer) }
                        .onEnded { _ in engine.attend(to: nil, source: .pointer) }
                )
                .gesture(
                    SpatialTapGesture(count: 2, coordinateSpace: .local)
                        .onEnded { tap in
                            engine.perform(tap.location.x < layout.headCenter.x ? .winkLeft : .winkRight)
                        }
                        .exclusively(before: SpatialTapGesture(count: 1, coordinateSpace: .local)
                            .onEnded { tap in react(to: tap.location) })
                )
                .onLongPressGesture(minimumDuration: 0.6) { engine.perform(.listen) }
        } else {
            content
        }
    }

    private func react(to point: CGPoint) {
        if layout.isOnHead(point) {
            // Boop: pick a playful reaction.
            engine.perform([.smile, .squint, .tilt, .surprised].randomElement()!)
        } else {
            engine.attend(to: layout.lookTarget(for: point), source: .pointer)
            engine.perform(.blink)
        }
    }
}

// MARK: - MTKView bridge

#if os(macOS)
private typealias Representable = NSViewRepresentable
#else
private typealias Representable = UIViewRepresentable
#endif

private struct MetalPersona: Representable {
    let engine: PersonaEngine
    let dark: Bool
    let verticalBias: Double

    final class Coordinator {
        var renderer: PersonaRenderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeView(_ context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.framebufferOnly = false  // The entrance blur writes to the drawable.
        view.sampleCount = PersonaRenderer.sampleCount
        view.preferredFramesPerSecond = 120
        view.clearColor = dark ? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
                               : MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
        #if os(iOS)
        view.isOpaque = true
        view.isUserInteractionEnabled = false   // SwiftUI handles gestures
        #endif
        let renderer = PersonaRenderer(view: view, engine: engine)
        renderer?.darkTarget = dark ? 1 : 0
        renderer?.verticalBias = verticalBias
        context.coordinator.renderer = renderer
        view.delegate = renderer
        return view
    }

    private func update(_ context: Context) {
        context.coordinator.renderer?.darkTarget = dark ? 1 : 0
        context.coordinator.renderer?.verticalBias = verticalBias
    }

    #if os(macOS)
    func makeNSView(context: Context) -> MTKView { makeView(context) }
    func updateNSView(_ view: MTKView, context: Context) { update(context) }
    #else
    func makeUIView(context: Context) -> MTKView { makeView(context) }
    func updateUIView(_ view: MTKView, context: Context) { update(context) }
    #endif
}

#if os(macOS)
struct CaptionLayout {
    let width, x, y, fontSize: CGFloat
    var columns: Int { max(8, min(72, Int(width / fontSize * 1.85))) }

    init(size: CGSize, bias: Double, position: CaptionPosition) {
        let body = PersonaLayout(size: size, verticalBias: bias)
        let half = size.width / 2
        let margin = min(32, size.width * 0.035)
        if position == .bottom {
            width = max(1, min(size.width - margin * 2, body.unit * 0.9))
            x = half
            y = min(size.height - 40, body.center.y + body.unit * 0.36)
        } else {
            // Bring the column closer on narrow stages, keeping clear of the face.
            let inset = max(body.unit * 0.18, min(body.unit * 0.44, half * 0.42))
            width = max(1, min(body.unit * 0.62, half - inset - margin))
            x = half + (position == .left ? -1 : 1) * (inset + width / 2)
            y = body.headCenter.y + body.unit * 0.075
        }
        fontSize = min(26, max(15, min(body.unit * 0.035, width / 10)))
    }
}

private struct ReplyCaptions: View {
    let engine: PersonaEngine
    let bias: Double
    @AppStorage(CaptionPosition.preferenceKey) private var position: CaptionPosition = .right
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var alignment: Alignment {
        switch position {
        case .left: .trailing
        case .bottom: .center
        case .right: .leading
        }
    }

    var body: some View {
        GeometryReader { geo in
            let layout = CaptionLayout(size: geo.size, bias: bias, position: position)
            let lines = engine.conversation.lines.suffix(position.lineCount)
            let size = layout.fontSize
            ZStack {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    let age = lines.count - index - 1
                    Text(verbatim: plain(line.text))
                        .font(.system(size: size * (age == 0 ? 1 : 0.88), weight: age == 0 ? .medium : .regular))
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .foregroundStyle(.primary)
                        .opacity([1.0, 0.68, 0.45][age])
                        .frame(width: layout.width, alignment: alignment)
                        .offset(y: -CGFloat(age) * size * 1.85)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 12)),
                            removal: .opacity.combined(with: .offset(y: -12))))
                }
            }
            .position(x: layout.x, y: layout.y)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.27), value: lines.map(\.id))
            .onChange(of: layout.columns, initial: true) { _, columns in
                engine.conversation.columnLimit = columns
            }
        }
        .allowsHitTesting(false)
    }

    private func plain(_ text: String) -> String {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? text
    }
}
#endif
