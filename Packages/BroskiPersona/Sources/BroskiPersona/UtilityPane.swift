import CoreImage.CIFilterBuiltins
import SwiftUI

struct UtilityPane: View {
    @Bindable var item: ToolWindow
    let kind: DisplayKind
    let value: String
    @State private var qr: CGImage?
    @State private var failed = false
    private var tokens: [String] { value.split { ",， \n\t".contains($0) }.map(String.init) }
    var body: some View {
        VStack(spacing: 12) {
            switch kind {
            case .calendar:
                DatePicker("日期", selection: $item.calendarDate, displayedComponents: .date).datePickerStyle(
                    .graphical
                ).labelsHidden()
                Text(item.calendarDate.formatted(date: .complete, time: .omitted))
            case .timer: timer
            case .clock: clocks
            case .color:
                ScrollView {
                    ForEach(Array(tokens.prefix(100).enumerated()), id: \.offset) { _, token in swatch(token) }
                }.textSelection(.enabled).lightScrollers()
            case .qr:
                Group {
                    if let qr {
                        Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit().padding(36)
                            .background(.white)
                    } else if failed {
                        Text("内容过长或无效，请缩短后重试")
                    } else {
                        ProgressView()
                    }
                }.task {
                    qr = Self.makeQR(value)
                    failed = qr == nil
                }
                Text(value).lineLimit(2).textSelection(.enabled)
            default: EmptyView()
            }
        }.padding(20).padding(.top, PaneChrome.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { PaneBar { PaneTitle(title: item.title, icon: kind.icon) } }
    }
    static func makeQR(_ text: String) -> CGImage? {
        guard !text.isEmpty, text.utf8.count <= 2300 else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.insetBy(dx: -4, dy: -4)
        return CIContext().createCGImage(output.composited(over: CIImage(color: .white)), from: extent)
    }
    @ViewBuilder private func swatch(_ token: String) -> some View {
        let s = token.hasPrefix("#") ? String(token.dropFirst()) : token
        let hex = s.count == 3 ? s.map { String(repeating: String($0), count: 2) }.joined() : s
        if hex.count == 6, let x = UInt32(hex, radix: 16) {
            let r = x >> 16
            let g = (x >> 8) & 255
            let b = x & 255
            HStack {
                RoundedRectangle(cornerRadius: 10).fill(
                    Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
                ).frame(height: 60).overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.25)))
                VStack(alignment: .leading) {
                    Text("#" + hex.uppercased()).bold()
                    Text("RGB \(r) \(g) \(b)").font(.caption)
                }.frame(width: 130, alignment: .leading)
            }
        } else {
            Text("无法识别 \(token)，请输入 #RGB 或 #RRGGBB")
        }
    }
    private var clocks: some View {
        let zones = tokens.isEmpty ? [TimeZone.current.identifier] : Array(tokens.prefix(32))
        return ScrollView {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                ForEach(Array(zones.enumerated()), id: \.offset) { _, id in
                    if let zone = TimeZone(identifier: id) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(id).font(.headline)
                                Text(tick.date.formatted(Date.FormatStyle(timeZone: zone).month().day().weekday()))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(tick.date.formatted(Date.FormatStyle(timeZone: zone).hour().minute().second()))
                                .font(.title.monospacedDigit())
                        }.padding(12)
                        Divider()
                    } else {
                        Text("未知时区 \(id)，请使用 Asia/Shanghai 这样的名称")
                    }
                }
            }
        }.lightScrollers()
    }
    @ViewBuilder private var timer: some View {
        if let minutes = Double(value), minutes > 0, minutes <= 525600 {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let left = max(0, item.deadline?.timeIntervalSince(tick.date) ?? item.remaining ?? minutes * 60)
                let seconds = Int(ceil(left))
                Text(String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
                    .font(.system(size: 64, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.35)
                if seconds == 0 { Text("时间到").foregroundStyle(.orange) }
                HStack {
                    Button(seconds == 0 ? "重新开始" : item.deadline == nil ? "开始" : "暂停") {
                        if let end = item.deadline, seconds > 0 {
                            item.remaining = max(0, end.timeIntervalSinceNow)
                            item.deadline = nil
                        } else {
                            item.deadline = Date().addingTimeInterval(seconds == 0 ? minutes * 60 : left)
                        }
                    }.buttonStyle(.borderedProminent)
                    Button("重置") {
                        item.deadline = nil
                        item.remaining = nil
                    }
                }
            }
        } else {
            Text("请输入大于 0 且不超过 525600 的分钟数")
        }
    }
}
