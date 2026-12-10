import BroskiPersona
import SwiftUI

struct DisplayComposer: View {
    let windows: ToolWindows
    @Environment(\.dismiss) private var dismiss
    @State private var kind: DisplayKind
    @State private var drafts: [DisplayKind: String] = [:]
    @State private var titles: [DisplayKind: String] = [:]
    @State private var language = ""

    init(windows: ToolWindows, initial: DisplayKind) {
        self.windows = windows
        _kind = State(initialValue: initial)
    }

    static func showcase(_ windows: ToolWindows) {
        let shanghai = "31.2304,121.4737"
        windows.openCode(DisplayKind.code.sample, language: "swift", title: "Trip.swift")
        windows.openHTML(DisplayKind.html.sample, title: "城市海报 · HTML")
        let map = windows.openContent(.map, value: shanghai, title: "上海 · 地图")
        windows.openContent(.weather, value: shanghai, title: "上海 · 天气")
        windows.openMarkdown(DisplayKind.markdown.sample, title: "上海漫步 · Markdown")
        windows.select(map)
    }

    private var value: String { drafts[kind, default: ""].trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        if kind == .timer { return Double(value).map { $0 > 0 && $0 <= 525600 } ?? false }
        if kind == .qr && value.utf8.count > 2300 { return false }
        return kind == .calendar || kind == .clock || !value.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("新建展示").font(.title2.bold())
                Spacer()
                Picker("类型", selection: $kind) {
                    ForEach(DisplayKind.allCases) { k in Label(k.rawValue, systemImage: k.icon).tag(k) }
                }.labelsHidden().pickerStyle(.menu).fixedSize()
            }
            Divider()
            TextField("窗口标题（可选）", text: Binding(get: { titles[kind, default: ""] }, set: { titles[kind] = $0 }))
                .textFieldStyle(.roundedBorder)
            if kind == .code {
                TextField("语言，例如 swift、python、js，留空自动识别", text: $language).textFieldStyle(.roundedBorder)
            }
            Text(kind.hint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if kind != .calendar {
                if [.map, .weather, .timer].contains(kind) {
                    TextField(
                        kind.sample, text: Binding(get: { drafts[kind, default: ""] }, set: { drafts[kind] = $0 })
                    ).textFieldStyle(.roundedBorder)
                } else {
                    TextEditor(text: Binding(get: { drafts[kind, default: ""] }, set: { drafts[kind] = $0 })).font(
                        .body.monospaced()
                    )
                    .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.secondary.opacity(0.25)))
                    .frame(minHeight: 100).id(kind)
                }
            }
            Spacer(minLength: 0)
            HStack {
                if kind != .calendar {
                    Button("填入示例") {
                        drafts[kind] = kind.sample
                        if kind == .code { language = "swift" }
                    }.disabled(!value.isEmpty)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("展示") {
                    let name = titles[kind, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                    let title =
                        name.isEmpty
                        ? ([.map, .weather].contains(kind) ? value + " · " + kind.rawValue : kind.rawValue) : name
                    let raw = [.map, .weather, .timer].contains(kind) ? value : drafts[kind, default: ""]
                    windows.openContent(
                        kind, value: raw, title: title,
                        language: kind == .code ? language.lowercased().trimmingCharacters(in: .whitespaces) : "")
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(!valid)
            }
        }.padding(24)
            #if os(macOS)
                .frame(minWidth: 480, idealWidth: 630, minHeight: 330, idealHeight: 490)
            #endif
    }
}

extension DisplayKind {
    fileprivate var hint: String {
        switch self {
        case .map, .weather: "输入地点名或纬度、经度。查询使用 Apple 地图和 Open-Meteo 在线服务，无需设备定位。"
        case .code: "粘贴代码，可高亮、换行和复制。代码不会执行。"
        case .html: "粘贴独立 HTML，可内嵌 CSS 和图片。默认禁用脚本，外部资源受限。"
        case .markdown: "支持标题、列表、表格、代码块、$公式$ 和 Mermaid 代码块。"
        case .table: "粘贴 CSV 或制表符分隔的数据，首行为列名。可筛选、排序和查看柱状图。"
        case .json: "粘贴 JSON，点击节点展开。JSONL 和 Notebook 请从文件打开。"
        case .math: "输入 KaTeX 支持的 LaTeX 公式。"
        case .diagram: "输入 Mermaid 流程图、时序图或其他图表。"
        case .geo: "粘贴 GeoJSON、GPX 或 KML。坐标和路线会叠加到在线地图。"
        case .records: "粘贴 iCalendar 或 vCard，预览常用字段，不写入系统。"
        case .clock: "输入时区名称，用空格或换行分隔。留空显示本地时间。"
        case .timer: "输入分钟数，可用小数。打开后点击开始，结束时窗口内提示。"
        case .color: "输入 #RGB 或 #RRGGBB 色值，用空格或换行分隔。"
        case .calendar: "打开可翻月和选择日期的日历，无需访问个人日程。"
        case .qr: "输入链接或文字，在本地生成二维码，最多 2300 字节。"
        case .svg: "粘贴完整 SVG 标记，作为矢量图片展示。"
        case .text: "粘贴笔记、日志或任意纯文本。"
        }
    }
    fileprivate var sample: String {
        switch self {
        case .map, .weather: "上海外滩"
        case .code:
            "import Foundation\n\nstruct Stop {\n    let name: String\n    let minutes: Int\n}\n\nlet walk = [\n    Stop(name: \"外滩\", minutes: 30),\n    Stop(name: \"苏州河\", minutes: 45)\n]\n\nlet total = walk.reduce(0) { $0 + $1.minutes }\nprint(total)"
        case .html:
            """
            <!doctype html><meta charset="utf-8">
            <style>
            body{margin:0;background:#142f40;color:#fff6db;font:16px system-ui}
            main{padding:8vw;background:radial-gradient(circle at 77% 35%,#ff8257 0 15%,transparent 15.2%),linear-gradient(165deg,transparent 68%,#23646b 68% 76%,#123e4a 76%);min-height:100vh;box-sizing:border-box}
            h1{font:700 13vw/1.05 serif;margin:10vh 0 4vh} small{letter-spacing:.25em}
            </style><main><small>CITY WALKS　 /　 01</small><h1>上海<br>Shanghai</h1>沿苏州河，走向外滩。</main>
            """
        case .markdown:
            "# 上海漫步\n\n沿着 **苏州河** 走到黄浦江，傍晚在外滩看灯光。\n\n| 路段 | 停留 |\n| --- | ---: |\n| 四行仓库 | 30 分钟 |\n| 外白渡桥 | 15 分钟 |\n| 外滩 | 30 分钟 |\n\n## 步行时间\n\n按每小时 4 公里估算，走 3 公里需要 $t = 3/4$ 小时。\n\n~~~swift\nlet minutes = 3.0 / 4 * 60\n~~~"
        case .table: "城市,步行距离 km,停留分钟\n上海,3.2,75\n杭州,5.1,120\n苏州,4.6,95"
        case .json: #"{"city":"上海","stops":["苏州河","外滩"],"walk":{"km":3.2,"minutes":75}}"#
        case .math: #"\int_{-\infty}^{\infty}e^{-x^2}\,dx=\sqrt{\pi}"#
        case .diagram: "flowchart LR\n A[选择城市] --> B{下雨吗}\n B -->|否| C[沿江漫步]\n B -->|是| D[参观博物馆]"
        case .svg:
            #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 500 280"><rect width="500" height="280" fill="midnightblue"/><circle cx="330" cy="120" r="70" fill="coral"/><path d="M0 240L180 90L310 215L420 150L500 210V280H0Z" fill="teal"/></svg>"#
        case .geo: #"{"type":"LineString","coordinates":[[121.484,31.245],[121.49,31.244],[121.489,31.236]]}"#
        case .records: "BEGIN:VCARD\nVERSION:3.0\nFN:小林\nEMAIL:lin@example.com\nEND:VCARD"
        case .clock: "Asia/Shanghai\nAsia/Tokyo\nEurope/London\nAmerica/New_York"
        case .timer: "25"
        case .color: "#142F40 #23646B #FF8257 #FFF6DB"
        case .qr: "https://github.com/XiaoTongYuCode/broski"
        case .calendar: ""
        case .text: "周末散步清单\n\n带上相机、水和一把折叠伞。"
        }
    }
}
