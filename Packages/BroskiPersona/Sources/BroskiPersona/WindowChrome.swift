import SwiftUI
import WebKit

enum PaneChrome {
    #if os(macOS)
    static let height: CGFloat = 34
    #else
    static let height: CGFloat = 52
    #endif

    // Style the actual WebKit scrollers, including nested tables and sandboxed HTML.
    // No wheel interception, polling, or communication between windows.
    @MainActor static func installScrollbars(in controller: WKUserContentController) {
        #if os(macOS)
            controller.addUserScript(
                WKUserScript(
                    source: scrollbarScript, injectionTime: .atDocumentEnd,
                    forMainFrameOnly: false, in: .defaultClient))
        #endif
    }

    static let scrollbarScript = #"""
        (() => {
          if (document.contentType !== 'text/html' || !document.head) return;
          const style = document.createElement('style');
          style.textContent = `
            @media (forced-colors: none) {
              ::-webkit-scrollbar { width: 10px !important; height: 10px !important }
              ::-webkit-scrollbar-track, ::-webkit-scrollbar-corner { background: transparent !important }
              ::-webkit-scrollbar-thumb {
                border: 3px solid transparent !important; border-radius: 999px !important;
                background: transparent !important; background-clip: padding-box !important;
              }
              :root:hover::-webkit-scrollbar-thumb, :root:hover ::-webkit-scrollbar-thumb,
              :root[data-broski-scrolling]::-webkit-scrollbar-thumb, :root[data-broski-scrolling] ::-webkit-scrollbar-thumb {
                background-color: rgba(126,133,146,.52) !important;
              }
              ::-webkit-scrollbar-thumb:hover, ::-webkit-scrollbar-thumb:active {
                border-width: 2px !important; background-color: rgba(126,133,146,.88) !important;
              }
            }
          `;
          document.head.append(style);
          let timer;
          const root = document.documentElement;
          addEventListener('scroll', () => {
            if (!timer) root.setAttribute('data-broski-scrolling','');
            clearTimeout(timer);
            timer = setTimeout(() => {
              timer = 0;
              root.removeAttribute('data-broski-scrolling');
            }, 850);
          }, {capture:true,passive:true});
        })();
        """#
}

private struct Frost: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let base = scheme == .dark ? Color(white: 0.12) : .white
        Rectangle().fill(.regularMaterial)
            .overlay(
                LinearGradient(
                    colors: [base.opacity(solid ? 1 : 0.52), base.opacity(solid ? 1 : 0.16)],
                    startPoint: .top, endPoint: .bottom)
            )
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.55),
                        .init(color: .black.opacity(0.77), location: 0.72),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            )
            .frame(height: PaneChrome.height + 10)
            .allowsHitTesting(false)
    }
}

struct PaneBar<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 5, content: content)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .buttonStyle(.plain)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: PaneChrome.height)
            .background(alignment: .top) { Frost() }
    }
}

struct PaneTitle: View {
    let title: String
    let icon: String
    var body: some View {
        Image(systemName: icon).font(.system(size: 12, weight: .medium))
            .frame(width: 18)
        Text(title).font(.system(size: 12, weight: .semibold)).truncationMode(.middle)
        Spacer(minLength: 2)
    }
}

extension View {
    func panePill() -> some View {
        self.padding(.horizontal, 6).frame(minWidth: 24, minHeight: PaneChrome.height - 10)
            .background(.thinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.7).allowsHitTesting(false))
            .contentShape(Capsule())
    }
}

// Keep scrolling native. Only the thumb draws above the content, with a wider
// transparent hit area so dragging does not require aiming at a four-point line.
#if os(macOS)
    private struct SlimScroller: ViewModifier {
        let top: CGFloat
        @State private var position = ScrollPosition(edge: .top)
        @State private var metrics = Metrics()
        @State private var hovering = false
        @State private var overThumb = false
        @State private var scrolling = false
        @GestureState private var dragStart: CGFloat?

        private struct Metrics: Equatable {
            var offset: CGFloat = 0
            var viewport: CGFloat = 0
            var extent: CGFloat = 0
            var range: CGFloat { max(0, extent - viewport) }
            var fraction: CGFloat { range > 0 ? min(1, max(0, offset / range)) : 0 }
        }

        func body(content: Content) -> some View {
            content
                .scrollIndicators(.never, axes: .vertical)
                .scrollPosition($position)
                .onScrollGeometryChange(for: Metrics.self) { g in
                    Metrics(
                        offset: g.contentOffset.y + g.contentInsets.top, viewport: g.containerSize.height,
                        extent: g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom)
                } action: { _, next in
                    metrics = next
                }
                .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
                .overlay(alignment: .topTrailing) {
                    let track = max(0, metrics.viewport - top - 12)
                    if metrics.range > 1 && track > 32 {
                        let length = max(28, track * metrics.viewport / metrics.extent)
                        let travel = track - length
                        let visible = hovering || scrolling || dragStart != nil
                        Capsule().fill(.secondary.opacity(overThumb || dragStart != nil ? 0.85 : 0.48))
                            .frame(width: overThumb || dragStart != nil ? 6 : 4, height: length)
                            .frame(width: 16).contentShape(Rectangle())
                            .onHover { overThumb = $0 }
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                    .updating($dragStart) { _, start, _ in
                                        if start == nil { start = metrics.fraction }
                                    }
                                    .onChanged { drag in
                                        let fraction =
                                            (dragStart ?? metrics.fraction) + drag.translation.height / travel
                                        position.scrollTo(y: min(1, max(0, fraction)) * metrics.range)
                                    }
                            )
                            .opacity(visible ? 1 : 0)
                            .animation(
                                visible ? .easeOut(duration: 0.12) : .easeOut(duration: 0.25).delay(0.45),
                                value: visible
                            )
                            .offset(y: top + 6 + metrics.fraction * travel)
                            .accessibilityHidden(true)
                    }
                }
                .onHover { hovering = $0 }
        }
    }
#endif

extension View {
    func lightScrollers(top: CGFloat = 0) -> some View {
        #if os(macOS)
            modifier(SlimScroller(top: top))
        #else
            self
        #endif
    }
}
