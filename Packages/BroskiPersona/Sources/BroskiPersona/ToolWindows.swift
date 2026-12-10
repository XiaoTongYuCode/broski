import Foundation
import Observation
import UniformTypeIdentifiers
import WebKit

public enum WindowPlacement: String, CaseIterable, Sendable {
    case left = "Left", below = "Below", right = "Right"
}

final class FileAccess {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

@MainActor @Observable
final class ToolWindow: Identifiable {
    enum Source {
        case file(FileAccess), web(URL), markdown(String), content(DisplayKind, String, String)
    }
    let id: UUID
    let displayInstance = UUID()
    var managed = false
    let source: Source
    var title: String
    var zoom = 1.0
    var aspect = 1.25
    var isBrowser: Bool {
        if case .web = source { return true }
        return false
    }
    var minimumReadingWidth: Double {
        switch source {
        case .web: return 320
        case .markdown: return 245
        case .content: return 320
        case .file(let file):
            return ["md", "markdown", "txt"].contains(file.url.pathExtension.lowercased()) ? 245 : 0
        }
    }
    let thumbnail = WindowThumbnail()
    var lastURL: URL?
    @ObservationIgnored weak var browser: WebPage?
    var expiresAt: Date?
    @ObservationIgnored var expiryTask: Task<Void, Never>?
    var playbackTime = 0.0
    var matches: [Point] = []
    var lastForecast: (point: Point, result: Forecast, fetched: Date)?
    var place: Point?
    var deadline: Date?
    var remaining: TimeInterval?
    var calendarDate = Date()

    init(_ source: Source, title: String, id: UUID = UUID()) {
        self.id = id
        self.source = source
        self.title = title
        switch source {
        case .web: aspect = 1.55
        case .markdown(let text): aspect = Self.readingAspect(text)
        case .content(let kind, _, _): aspect = kind.aspect
        case .file(let file):
            if ["pdf", "doc", "docx"].contains(file.url.pathExtension.lowercased()) { aspect = 0.76 }
        }
    }

    // Estimate a comfortable reading viewport once, independently of the
    // rendered width. Measuring wrapped lines during resizing causes feedback.
    static func readingAspect(_ text: String) -> Double {
        let sample = text.prefix(1600)
        let lines = sample.split(separator: "\n", omittingEmptySubsequences: false)
        let rows = lines.reduce(0) { $0 + max(1, ($1.count + 41) / 42) }
        return min(1.65, max(0.86, 16 / Double(rows + 3)))
    }
}

/// Shared commands for tool hosts, window controls and gesture input.
@MainActor @Observable
public final class ToolWindows {
    #if os(macOS)
    public let codex = CodexPreview()
    public let previews = ToolPreviews()
    public let displaySocket = DisplaySocket()
    #endif
    /// Applies to newly opened DSH displays. Local files stay open by default.
    public var defaultDisplaySeconds = 0
    @ObservationIgnored var onInteraction: (() -> Void)?
    public var placement: WindowPlacement = .below { didSet { onInteraction?() } }
    private(set) var items: [ToolWindow] = []
    public private(set) var selected: UUID?
    public var count: Int { items.count }
    var index: Int { items.firstIndex { $0.id == selected } ?? 0 }
    var current: ToolWindow? { items.isEmpty ? nil : items[index] }
    var look: SIMD2<Double>?

    public init() {}

    @discardableResult
    public func openFile(_ url: URL) -> UUID {
        append(ToolWindow(.file(FileAccess(url)), title: url.lastPathComponent))
    }

    public static func webURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    @discardableResult
    public func openWeb(_ url: URL) -> UUID? {
        guard let address = Self.webURL(url.absoluteString) else { return nil }
        return append(ToolWindow(.web(address), title: address.host ?? address.absoluteString))
    }

    @discardableResult
    public func openMarkdown(_ text: String, title: String) -> UUID {
        append(ToolWindow(.markdown(text), title: title))
    }

    /// Open a typed result without writing a temporary file.
    @discardableResult
    public func openContent(_ kind: DisplayKind, value: String, title: String? = nil, language: String = "") -> UUID {
        append(ToolWindow(.content(kind, value, language), title: title ?? kind.rawValue))
    }

    @discardableResult
    public func openCode(_ code: String, language: String = "", title: String = "代码") -> UUID {
        openContent(.code, value: code, title: title, language: language)
    }

    @discardableResult
    public func openHTML(_ html: String, title: String = "HTML") -> UUID {
        openContent(.html, value: html, title: title)
    }

    @discardableResult
    public func openMap(_ place: String) -> UUID { openContent(.map, value: place, title: place) }

    @discardableResult
    public func openWeather(_ place: String) -> UUID { openContent(.weather, value: place, title: place + " · 天气") }

    /// Bring a browser window forward and load a new address, including
    /// when its previous WebKit view has already left the visible group.
    @discardableResult
    public func navigate(_ id: UUID, to url: URL) -> Bool {
        guard let item = items.first(where: { $0.id == id }), case .web = item.source,
              let address = Self.webURL(url.absoluteString) else { return false }
        selected = id
        item.lastURL = address
        item.browser?.load(address)
        return true
    }

    /// Returns the mounted WebKit page for navigation, history and other
    /// browser controls. Select an offscreen window before using its page.
    public func webPage(for id: UUID) -> WebPage? {
        items.first { $0.id == id }?.browser
    }

    func installDisplay(_ source: ToolWindow.Source, title: String, replacing old: ToolWindow?) -> ToolWindow {
        let item = ToolWindow(source, title: title, id: old?.id ?? UUID())
        item.managed = true
        if let old, let i = items.firstIndex(where: { $0 === old }) {
            item.zoom = old.zoom
            item.expiresAt = old.expiresAt
            item.expiryTask = old.expiryTask
            items[i] = item
        } else {
            _ = append(item)
        }
        return item
    }

    private func append(_ item: ToolWindow) -> UUID {
        onInteraction?()
        items.append(item)
        selected = item.id
        return item.id
    }

    public func select(_ id: UUID) {
        if items.contains(where: { $0.id == id }) { onInteraction?(); selected = id }
    }

    public func move(by delta: Int) {
        guard !items.isEmpty else { return }
        onInteraction?()
        selected = items[(index + delta % count + count) % count].id
    }

    public func setZoom(_ value: Double) {
        guard value.isFinite else { return }
        onInteraction?()
        current?.zoom = min(4, max(0.65, value))
    }

    public func close(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].expiryTask?.cancel()
        items.remove(at: i)
        if selected == id { selected = items.isEmpty ? nil : items[min(i, count - 1)].id }
        if items.isEmpty { look = nil }
    }

    public func closeAll() {
        for item in items { item.expiryTask?.cancel() }
        items.removeAll()
        selected = nil
        look = nil
    }
}

/// The selected window leads the near pair. Wrap neighbours around both
/// ends so the two wings stay populated even at the first and last item.
struct WindowOrbit {
    let size: CGSize
    let count: Int
    let index: Int
    let placement: WindowPlacement
    let zoom: Double

    // One live pair and a bounded stack on either side. Even huge sessions
    // keep a small view tree. Selecting any ID recentres the stack around it.
    static let maxDepth = 10

    var visible: [Int] {
        guard count > 0 else { return [] }
        if expanded { return [index] }
        if count <= 2 { return Array(0..<count) }
        let n = min(count, 2 + 2 * Self.maxDepth)
        let left = (n - 1) / 2
        return (0..<n).map { (index + count + $0 - left) % count }
    }

    // Signed ring distance. The opposite item of an even ring goes right.
    private func offset(_ i: Int) -> Int {
        let forward = (i - index + count) % count
        return forward > count / 2 ? forward - count : forward
    }

    func depth(_ i: Int) -> Int {
        guard count >= 3 else { return 0 }
        let d = offset(i)
        return d < 0 || count == 3 ? abs(d) : max(0, d - 1)
    }

    func wing(_ i: Int) -> Double {
        depth(i) == 0 ? 0 : (offset(i) < 0 ? -1 : 1)
    }

    static let fillZoom = 2.5
    var expansion: Double { min(1, max(0, (zoom - 1) / (Self.fillZoom - 1))) }
    var expanded: Bool { expansion == 1 }

    func frame(_ i: Int, aspect: (Int) -> Double) -> CGRect {
        let side = wing(i)
        let rect = baseFrame(i, aspect: aspect(i))
        if side != 0, count > 4 {
            // Expose the top edge of every successive pair and leave a clear
            // central corridor for the face, even for mixed portrait/landscape.
            let level = depth(i)
            let last = min(Self.maxDepth, (count - 1) / 2)
            let h = max(1, size.height - 62)
            let span = min(max(1, size.width - 24), h * 1.95)
            let t = Double(level - 1) / Double(max(1, last - 1))
            let scale = pow(0.79, Double(level - 1))
            let width = rect.width * scale, height = rect.height * scale
            let distance = span * (0.35 - 0.17 * t)
            let y = 8 + h * 0.34 * (1 - t)
            return CGRect(x: size.width / 2 + side * distance - width / 2,
                          y: y, width: width, height: height)
        }
        if side != 0 {
            // Anchor the wing to the actual neighbouring edge. Portrait files
            // leave much more space than landscape files in the same slot.
            let neighbour = side < 0 || count == 3 ? index : (index + 1) % count
            let front = baseFrame(neighbour, aspect: aspect(neighbour))
            let edge = side < 0 ? size.width / 2 - front.minX : front.maxX - size.width / 2
            let distance = min((size.width - rect.width) / 2 - 10,
                               max(min(size.width - 24, size.height * 1.95) * 0.13 + rect.width / 2, edge + rect.width * 0.14))
            let y = max(8, front.minY - rect.height * 0.52)
            return CGRect(x: size.width / 2 + side * distance - rect.width / 2,
                          y: y, width: rect.width, height: rect.height)
        }
        let t = i == index ? expansion : 0
        return CGRect(x: rect.minX * (1 - t), y: rect.minY * (1 - t),
                      width: rect.width + (size.width - rect.width) * t,
                      height: rect.height + (size.height - 52 - rect.height) * t)
    }

    private func baseFrame(_ i: Int, aspect: Double) -> CGRect {
        let w = max(1, size.width - 24), h = max(1, size.height - 62)
        let side = wing(i)
        let singleSide = count == 1 && placement != .below
        let pair = count == 2 || count >= 4
        let span = min(w, h * 1.95)
        let maxWidth = side != 0 ? span * 0.285 :
            pair ? span * 0.365 : singleSide ? w * 0.46 : min(w * 0.92, span * 0.68)
        let maxHeight = h * (side != 0 ? 0.42 : singleSide ? 0.69 : 0.51)
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 1
        let scale = i == index ? min(1, zoom) : 1
        let width = min(maxWidth, maxHeight * ratio) * scale
        let height = width / ratio
        let x: Double
        if side != 0 { return CGRect(origin: .zero, size: CGSize(width: width, height: height)) }
        if pair {
            let left = count == 2 ? i == 0 : i == index
            x = (left ? -1 : 1) * (span * 0.025 + width / 2)
        } else if singleSide {
            x = (placement == .left ? -1 : 1) * (w - width) / 2
        } else { x = 0 }
        let y = singleSide ? h * 0.5 : min(h * 0.735, h * 0.53 + height / 2)
        return CGRect(x: size.width / 2 + x - width / 2, y: 6 + y - height / 2,
                      width: width, height: height)
    }
}
