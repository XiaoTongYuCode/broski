import SwiftUI
import WebKit

struct RichPreview: View {
    let item: ToolWindow
    let kind: DisplayKind
    let text: String
    let language: String
    let title: String
    @State private var source = false
    @State private var scripts = false
    @State private var page: WebPage?
    @State private var failure: String?

    private static func configuration() -> WebPage.Configuration {
        var c = WebPage.Configuration()
        c.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        PaneChrome.installScrollbars(in: controller)
        c.userContentController = controller
        return c
    }

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView("无法预览", systemImage: "doc", description: Text(failure))
            } else if let page {
                WebView(page)
                    .previewThumbnail(item, page: page)
                    .backgroundExtensionEffect()
                    .safeAreaInset(edge: .top, spacing: 0) {
                        Color.clear.frame(height: kind == .html && !source ? PaneChrome.height : 0)
                            .allowsHitTesting(false)
                    }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            PaneBar {
                PaneTitle(title: title, icon: kind.icon)
                if kind == .html && !source {
                    Button {
                        scripts.toggle()
                    } label: {
                        Label(scripts ? "停用脚本" : "运行脚本", systemImage: scripts ? "stop.fill" : "play")
                            .foregroundStyle(scripts ? Color.accentColor : .primary).panePill()
                    }
                    .help("仅对可信 HTML 开启。脚本在隔离框架中运行，外部资源仍受限制。")
                }
                if kind != .text && kind != .code {
                    Button {
                        source.toggle()
                    } label: {
                        Text(source ? "预览" : "源码").panePill()
                    }
                }
                Button {
                    #if os(macOS)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    #else
                        UIPasteboard.general.string = text
                    #endif
                } label: {
                    Image(systemName: "doc.on.doc").panePill()
                }.help("复制原文")
            }
        }
        .task(id: [source, scripts]) {
            let mode = source ? DisplayKind.code : kind
            let lang = source && language.isEmpty ? kind.rawValue.lowercased() : language
            let allow = scripts
            failure = nil
            do {
                let html = try await Task.detached(priority: .userInitiated) { [text] in
                    try PreviewDocument.render(mode, text, lang, allow)
                }.value
                guard !Task.isCancelled else { return }
                let target =
                    page ?? WebPage(configuration: Self.configuration(), navigationDecider: LocalNavigation())
                page = target
                target.load(html: html)
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}

private struct LocalNavigation: WebPage.NavigationDeciding {
    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async
        -> WKNavigationActionPolicy
    {
        guard let url = action.request.url else { return .cancel }
        if action.navigationType == .linkActivated, action.source.isMainFrame,
            ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        {
            #if os(macOS)
                NSWorkspace.shared.open(url)
            #else
                await UIApplication.shared.open(url)
            #endif
            return .cancel
        }
        return url.scheme == "about" ? .allow : .cancel
    }
}

enum PreviewDocument {
    static func render(_ kind: DisplayKind, _ text: String, _ language: String, _ scripts: Bool) throws -> String {
        func asset(_ name: String) throws -> String {
            guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Preview")
            else {
                throw PreviewError("缺少预览资源 " + name)
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        var files = [String]()
        var styles = ["reader.css"]
        let mode: String
        switch kind {
        case .markdown:
            mode = "md"
            files = ["markdown.js", "highlight.js", "clean.js"]
            styles.append("highlight.css")
            if text.contains("$") || text.contains("\\(") || text.contains("\\[") {
                files += ["math.js", "auto.js"]
                styles.append("math.css")
            }
            if text.contains("~~~mermaid") || text.contains("\u{60}\u{60}\u{60}mermaid") {
                files.append("diagram.js")
            }
        case .math:
            mode = "math"
            files = ["math.js"]
            styles.append("math.css")
        case .diagram:
            mode = "diagram"
            files = ["diagram.js", "clean.js"]
        case .code:
            mode = "code"
            files = ["highlight.js"]
            styles.append("highlight.css")
        case .html: mode = "html"
        case .svg: mode = "svg"
        case .table:
            mode = "table"
            files = ["csv.js"]
        case .json: mode = "json"
        case .records: mode = "records"
        default: mode = "text"
        }
        let payload = try JSONSerialization.data(withJSONObject: [mode, text, language, scripts])
            .base64EncodedString()
        let css = try styles.map(asset).joined(separator: "\n")
        let js = try (files + ["reader.js"]).map {
            "<script>"
                + (try asset($0)).replacingOccurrences(
                    of: "</script", with: "<\\/script", options: .caseInsensitive) + "\n</script>"
        }.joined()
        return """
            <!doctype html><html><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; frame-src 'self' about:; base-uri 'none'; form-action 'none'">
            <style>\(css) body:has(main:not(.frame)){padding-top:\(Int(PaneChrome.height))px;scroll-padding-top:\(Int(PaneChrome.height))px} html{scroll-padding-top:\(Int(PaneChrome.height))px} iframe{display:block}</style></head><body><main></main><script>const payload="\(payload)"</script>\(js)</body></html>
            """
    }
}
