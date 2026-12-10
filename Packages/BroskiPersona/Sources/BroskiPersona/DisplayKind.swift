import AVKit
import SwiftUI
import UniformTypeIdentifiers

public enum DisplayKind: String, CaseIterable, Identifiable, Sendable {
    case code = "代码"
    case html = "HTML"
    case markdown = "Markdown"
    case text = "纯文本"
    case json = "JSON"
    case table = "表格与图表"
    case svg = "SVG"
    case math = "数学公式"
    case diagram = "Mermaid"
    case map = "地图与位置"
    case weather = "天气"
    case clock = "世界时钟"
    case timer = "倒计时"
    case qr = "二维码"
    case color = "色板"
    case calendar = "日历"
    case geo = "地理数据"
    case records = "日程与联系人"
    public var id: String { rawValue }
    public var icon: String {
        switch self {
        case .code: "chevron.left.forwardslash.chevron.right"
        case .html: "safari"
        case .markdown: "doc.richtext"
        case .text: "text.alignleft"
        case .json: "curlybraces"
        case .table: "tablecells"
        case .svg: "beziercurve"
        case .math: "function"
        case .diagram: "point.3.connected.trianglepath.dotted"
        case .map, .geo: "map"
        case .weather: "cloud.sun"
        case .clock: "clock"
        case .timer: "timer"
        case .qr: "qrcode"
        case .color: "paintpalette"
        case .calendar: "calendar"
        case .records: "person.crop.rectangle"
        }
    }
    var aspect: Double {
        switch self {
        case .qr, .calendar, .timer: 1
        case .weather, .clock, .color: 1.25
        default: 1.55
        }
    }
    static func file(_ url: URL) -> Self? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "md", "mdown", "markdown", "mkd", "mdx", "rmd": return .markdown
        case "html", "htm", "xhtml": return .html
        case "svg": return .svg
        case "json", "jsonl", "ndjson", "ipynb", "har": return .json
        case "csv", "tsv", "tab", "psv": return .table
        case "mmd", "mermaid": return .diagram
        case "tex", "latex": return .math
        case "geojson", "gpx", "kml": return .geo
        case "ics", "vcf", "vcard": return .records
        case "txt", "log", "srt", "vtt", "rst", "org": return .text
        case "rtf", "rtfd", "pdf", "webloc", "url": return nil
        default: break
        }
        let names = [
            "makefile", "dockerfile", "gemfile", "podfile", "license", "readme", ".gitignore", ".env",
            ".editorconfig", "cmakelists.txt",
        ]
        let extensions =
            "swift m mm h c cpp hpp cc cs java kt kts go rs py pyw rb php js jsx mjs cjs ts tsx vue svelte astro css scss sass less sh bash zsh fish ps1 sql graphql gql xml plist yaml yml toml ini cfg conf env lua r scala dart ex exs erl hs clj fs jl pl groovy gradle bat diff patch zig sol proto metal glsl frag vert lock jsonc json5 properties dockerfile tf nginx"
            .split(separator: " ")
        if names.contains(url.lastPathComponent.lowercased()) || extensions.contains(Substring(ext)) {
            return .code
        }
        guard let type = UTType(filenameExtension: ext),
            type.conforms(to: .plainText) || type.conforms(to: .sourceCode)
        else { return nil }
        return type.conforms(to: .sourceCode) ? .code : .text
    }
}

struct TypedPane: View {
    let item: ToolWindow
    let kind: DisplayKind
    let value: String
    let language: String
    @ViewBuilder var body: some View {
        switch kind {
        case .map, .weather, .geo: PlacePane(item: item, kind: kind, query: value)
        case .clock, .timer, .qr, .color, .calendar: UtilityPane(item: item, kind: kind, value: value)
        default: RichPreview(item: item, kind: kind, text: value, language: language, title: item.title)
        }
    }
}

struct FileTextPreview: View {
    let item: ToolWindow
    let url: URL
    let kind: DisplayKind
    @State private var text: String?
    @State private var error: String?
    var body: some View {
        Group {
            if let text {
                TypedPane(item: item, kind: kind, value: text, language: url.pathExtension.lowercased())
            } else if let error {
                ContentUnavailableView("无法预览", systemImage: "doc", description: Text(error))
            } else {
                ProgressView()
            }
        }.task(id: url) {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    let limit = 4 * 1024 * 1024
                    let data = try handle.read(upToCount: limit + 1) ?? Data()
                    guard data.count <= limit else { throw PreviewError("文本预览上限为 4 MB，请用原应用打开较大的文件。") }
                    if url.pathExtension.lowercased() == "plist",
                        let object = try? PropertyListSerialization.propertyList(from: data, format: nil)
                    {
                        return String(
                            decoding: try PropertyListSerialization.data(
                                fromPropertyList: object, format: .xml, options: 0), as: UTF8.self)
                    }
                    if data.starts(with: [255, 254]) || data.starts(with: [254, 255]),
                        let s = String(data: data, encoding: .utf16)
                    {
                        return s
                    }
                    if let s = String(data: data, encoding: .utf8) {
                        return s.hasPrefix("\u{feff}") ? String(s.dropFirst()) : s
                    }
                    throw PreviewError("请将文件保存为 UTF-8 或带 BOM 的 UTF-16。")
                }.value
                guard !Task.isCancelled else { return }
                item.aspect = kind.aspect
                text = result
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct PreviewError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct AudioPane: View {
    let item: ToolWindow
    let url: URL
    let selected: Bool
    @State private var player: AVPlayer?
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform").font(.system(size: 52)).foregroundStyle(.tint)
            Text(item.title).font(.headline).lineLimit(2)
            VideoPlayer(player: player).frame(height: 100)
        }.padding().onAppear {
            let p = AVPlayer(url: url)
            if item.playbackTime > 0 { p.seek(to: CMTime(seconds: item.playbackTime, preferredTimescale: 600)) }
            player = p
        }.onChange(of: selected) { _, active in if !active { player?.pause() } }
            .onDisappear {
                player?.pause()
                item.playbackTime = player?.currentTime().seconds ?? 0
                player = nil
            }
    }
}
