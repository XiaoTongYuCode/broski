import SwiftUI
import WebKit

struct ToolPreview: Decodable, Identifiable {
    enum Kind: String, Decodable { case read, edit, web }
    let id = UUID()
    let kind: Kind
    let title: String
    var text: String?
    var url: URL?
    enum CodingKeys: String, CodingKey { case kind, title, text, url }
}

@MainActor @Observable
public final class ToolPreviews {
    public var enabled = true { didSet { if !allowed { clear() } } }
    public private(set) var size = CGSize.zero
    public var wide: Bool { size.width >= 900 && size.width > size.height && size.height > 0 }
    public var allowed: Bool { enabled && wide }
    private(set) var slots: [ToolPreview?] = [nil, nil]
    private var pending: [ToolPreview] = []
    @ObservationIgnored private var timers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var showing = Set<UUID>()

    func resize(_ value: CGSize) {
        size = value
        if !allowed { clear() }
    }

    public func clear() {
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        showing.removeAll()
        pending.removeAll()
        slots = [nil, nil]
    }

    func enqueue(_ card: ToolPreview) {
        guard allowed else { return }
        if card.kind == .web {
            guard let url = card.url, Self.accepts(url) else { return }
        } else if card.text == nil { return }
        pending.append(card)
        fill()
    }

    static func accepts(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host.contains("."), !host.contains(":"),
              !host.allSatisfy({ $0.isNumber || $0 == "." }),
              ![".local", ".localhost", ".internal"].contains(where: { host.hasSuffix($0) }),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return ["https", "http"].contains(url.scheme?.lowercased() ?? "")
    }

    private func fill() {
        for i in slots.indices where slots[i] == nil && !pending.isEmpty {
            let card = pending.removeFirst()
            slots[i] = card
            // Bound stalled navigation and slots whose view never mounts.
            expire(card.id, after: .seconds(5))
        }
    }

    func ready(_ id: UUID) {
        guard slots.contains(where: { $0?.id == id }), showing.insert(id).inserted else { return }
        expire(id, after: .seconds(1))
    }

    private func expire(_ id: UUID, after delay: Duration) {
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let i = self.slots.firstIndex(where: { $0?.id == id }) else { return }
            self.timers[id] = nil
            self.showing.remove(id)
            self.slots[i] = nil
            self.fill()
        }
    }

    var summary: [String: Any] {
        let active = slots.compactMap { $0 }.map { ["kind": $0.kind.rawValue, "phase": showing.contains($0.id) ? "showing" : "loading"] }
        return ["allowed": allowed, "width": Int(size.width), "height": Int(size.height),
                "active": active, "queued": pending.count]
    }
}

#if os(macOS)
/// Transient windows have their own slots so ordinary documents keep their focus,
/// zoom, browser history and position in the orbit.
struct ToolPreviewStage: View {
    let previews: ToolPreviews
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                ForEach(previews.slots.indices, id: \.self) { i in
                    if let card = previews.slots[i], previews.allowed {
                        preview(card)
                            .frame(width: min(460, size.width * 0.32), height: min(390, size.height * 0.49))
                            .background(.regularMaterial, in: .rect(cornerRadius: 15))
                            .clipShape(.rect(cornerRadius: 15))
                            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.12)) }
                            .shadow(color: .black.opacity(0.17), radius: 16, y: 7)
                            .position(x: size.width * (i == 0 ? 0.19 : 0.81), y: size.height * 0.53)
                            .id(card.id)
                            .transition(.opacity.combined(with: .scale(scale: calm ? 1 : 0.97)))
                    }
                }
            }
            .animation(calm ? nil : .easeOut(duration: 0.14), value: previews.slots.map { $0?.id })
            .onChange(of: size, initial: true) { _, value in previews.resize(value) }
            .onDisappear { previews.resize(.zero) }
        }
        .allowsHitTesting(false)
    }

    private func preview(_ card: ToolPreview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneBar {
                PaneTitle(title: card.url?.host ?? card.title,
                          icon: card.kind == .web ? "globe" : card.kind == .edit ? "pencil" : "doc.text")
            }
            Divider()
            if let url = card.url, card.kind == .web {
                PreviewBrowser(url: url, title: card.title) { previews.ready(card.id) }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array((card.text ?? "").components(separatedBy: "\n").prefix(32).enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line)
                            .foregroundStyle(card.kind == .edit && line.hasPrefix("+") ? Color.green :
                                card.kind == .edit && line.hasPrefix("−") ? Color.red : Color.primary)
                            .lineLimit(2)
                    }
                }
                .font(.system(size: 13, design: .monospaced))
                .padding(14)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .onAppear { previews.ready(card.id) }
            }
        }
    }
}

private struct PreviewBrowser: NSViewRepresentable {
    let url: URL
    let title: String
    let ready: @MainActor () -> Void

    func makeCoordinator() -> Delegate { Delegate(url: url, ready: ready) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        let placeholder = NSTextField(wrappingLabelWithString: title + "\n" + (url.host ?? ""))
        placeholder.font = .systemFont(ofSize: 15, weight: .medium)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            placeholder.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            placeholder.topAnchor.constraint(equalTo: view.topAnchor, constant: 16)
        ])
        context.coordinator.placeholder = placeholder
        view.pageZoom = 0.65
        view.load(URLRequest(url: url, timeoutInterval: 4))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Delegate) {
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Delegate: NSObject, WKNavigationDelegate {
        weak var placeholder: NSTextField?
        let url: URL
        let ready: @MainActor () -> Void
        init(url: URL, ready: @escaping @MainActor () -> Void) { self.url = url; self.ready = ready }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true, let next = action.request.url,
                  ToolPreviews.accepts(next), next.host?.lowercased() == url.host?.lowercased(),
                  !action.shouldPerformDownload else { return .cancel }
            return .allow
        }
        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            response.canShowMIMEType ? .allow : .cancel
        }
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { placeholder?.removeFromSuperview(); ready() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { ready() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { ready() }
    }
}
#endif
