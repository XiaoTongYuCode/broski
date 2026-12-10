#if os(macOS)
import SwiftUI
import ImageIO
import CoreImage
@preconcurrency import ScreenCaptureKit

public enum CodexSurface: String, CaseIterable, Decodable, Sendable {
    case computer, browser
    public var title: String { self == .computer ? "电脑操作" : "浏览器操作" }
}

private final class WindowFrames: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])
    // Keep only the latest frame when the main actor is busy rendering the stage.
    let frames = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
    deinit { frames.continuation.finish() }
    func stream(_ stream: SCStream, didStopWithError error: Error) { frames.continuation.finish() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let value = info[.status] as? Int, SCFrameStatus(rawValue: value) == .complete else { return }
        let frame = CIImage(cvPixelBuffer: buffer)
        if let image = context.createCGImage(frame, from: frame.extent) { frames.continuation.yield(image) }
    }
}

@MainActor @Observable
final class CodexSlot {
    struct Call: Hashable { let session, id: String }
    private(set) var frame: CGImage?
    private(set) var live = false
    private(set) var source: SCContentFilter?
    private(set) var error: String?
    private var calls: [Call: ContinuousClock.Instant] = [:]
    private var stream: SCStream?
    private var output: WindowFrames?
    private var consumer: Task<Void, Never>?
    private var generation = UUID()
    private var visibleUntil: ContinuousClock.Instant?
    private var firstFrameDeadline: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private let minimum: Duration
    init(minimum: Duration = .seconds(1)) { self.minimum = minimum }

    func select(_ filter: SCContentFilter?) {
        clear()
        source = filter
        error = nil
    }

    func begin(_ call: Call) {
        if frame != nil { visibleUntil = .now + minimum }
        calls[call] = .now + .seconds(300)
        if let source, stream == nil { start(source) }
        schedule()
    }

    var isStreaming: Bool { stream != nil && live }

    func contains(_ call: Call) -> Bool { calls[call] != nil }

    func end(_ call: Call, image: CGImage?) {
        guard calls.removeValue(forKey: call) != nil else { return }
        // A returned tool image belongs to this call. The manually shared
        // window may be showing a different tab, so prefer the actual result.
        if let image {
            if calls.isEmpty { stopCapture() }
            display(image, live: false)
        }
        schedule()
    }

    func finish(session: String) {
        guard calls.keys.contains(where: { $0.session == session }) else { return }
        calls = calls.filter { $0.key.session != session }
        if calls.isEmpty { stopCapture() }
        schedule()
    }

    func hideScreenshot() {
        guard frame != nil, !live else { return }
        frame = nil
        visibleUntil = nil
        schedule()
    }

    private func start(_ filter: SCContentFilter) {
        let config = SCStreamConfiguration()
        let rect = filter.contentRect
        // A 1× display can leave most of a forced 2× buffer transparent.
        let scale = min(1280 / max(1, rect.width), 900 / max(1, rect.height), max(1, CGFloat(filter.pointPixelScale)))
        config.ignoreShadowsSingleWindow = true
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.width = max(2, Int(rect.width * scale))
        config.height = max(2, Int(rect.height * scale))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 6)
        config.queueDepth = 3
        config.showsCursor = true
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let token = UUID()
        generation = token
        firstFrameDeadline = .now + .seconds(5)
        let frames = WindowFrames()
        consumer = Task { [weak self, images = frames.frames.stream] in
            for await image in images {
                guard self?.generation == token else { return }
                self?.display(image, live: true)
            }
            if self?.generation == token { self?.failed() }
        }
        let capture = SCStream(filter: filter, configuration: config, delegate: frames)
        stream = capture
        output = frames
        do {
            try capture.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label: "Broski.Codex.frames"))
            capture.startCapture { [weak self] error in
                guard error != nil else { return }
                Task { @MainActor in
                    if self?.generation == token { self?.failed() }
                }
            }
        } catch { failed() }
    }

    private func failed() {
        stopCapture()
        if live { frame = nil; visibleUntil = nil; live = false }
        source = nil
        error = "共享已结束，请重新选择窗口。"
        schedule()
    }

    private func stopCapture() {
        generation = UUID()
        consumer?.cancel()
        consumer = nil
        stream?.stopCapture { _ in }
        stream = nil
        output = nil
        firstFrameDeadline = nil
    }

    private func display(_ image: CGImage, live: Bool) {
        let first = frame == nil
        frame = image
        self.live = live
        if live {
            if firstFrameDeadline != nil && !first { visibleUntil = .now + minimum }
            firstFrameDeadline = nil
        }
        if first { visibleUntil = .now + .seconds(5) } // Bound an unmounted stage.
        if !live && !first { visibleUntil = .now + minimum }
        if first || !live || calls.isEmpty { schedule() }
    }

    func appeared() {
        guard frame != nil else { return }
        visibleUntil = .now + minimum
        schedule()
    }

    // One timer per surface, including overlapping calls and missing end events.
    private func schedule() {
        timer?.cancel()
        let now = ContinuousClock.now
        calls = calls.filter { $0.value > now }
        if let deadline = firstFrameDeadline, deadline <= now { failed(); return }
        var next = calls.values.min()
        if let deadline = firstFrameDeadline { next = min(next ?? deadline, deadline) }
        if calls.isEmpty {
            if firstFrameDeadline == nil { stopCapture() }
            if let until = visibleUntil, until > now { next = min(next ?? until, until) }
            else if firstFrameDeadline == nil { clear(); return }
        }
        guard let next else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            self?.schedule()
        }
    }

    func clear() {
        timer?.cancel()
        timer = nil
        calls.removeAll()
        stopCapture()
        frame = nil
        live = false
        visibleUntil = nil
    }
}

@MainActor @Observable
public final class CodexPreview: NSObject, SCContentSharingPickerObserver {
    let computer = CodexSlot(), browser = CodexSlot()
    public var screenshots = false { didSet { if !screenshots { computer.hideScreenshot(); browser.hideScreenshot() } } }
    public private(set) var message = ""
    private var picking: CodexSurface?
    private var observing = false
    func slot(_ kind: CodexSurface) -> CodexSlot { kind == .computer ? computer : browser }
    public func selected(_ kind: CodexSurface) -> Bool { slot(kind).source != nil }
    public func status(_ kind: CodexSurface) -> String {
        let item = slot(kind)
        return item.error ?? (item.source?.includedWindows.first?.title ?? (selected(kind) ? "已选择窗口" : "未选择"))
    }
    func heading(_ kind: CodexSurface) -> String {
        let item = slot(kind)
        let prefix = "Codex · " + kind.title
        guard item.live else { return prefix + " · 工具截图" }
        let window = item.source?.includedWindows.first
        let name = window?.owningApplication?.applicationName ?? "所选窗口"
        return prefix + " · " + name + (item.isStreaming ? "（固定共享）" : "（最后画面）")
    }
    public func remove(_ kind: CodexSurface) { slot(kind).select(nil) }
    public func disconnect() {
        picking = nil
        for kind in CodexSurface.allCases { remove(kind) }
        screenshots = false
        if observing {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
            observing = false
        }
    }
    public func choose(_ kind: CodexSurface) {
        let picker = SCContentSharingPicker.shared
        if !observing { picker.add(self); observing = true }
        picking = kind
        message = ""
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "com.joeblau.broski"]
        picker.defaultConfiguration = config
        picker.isActive = true
        picker.present(using: .window)
    }
    nonisolated public func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard let kind = picking else { return }
            picking = nil
            guard filter.includedWindows.count == 1 else { message = "请选择单个窗口。"; return }
            slot(kind).select(filter)
        }
    }
    nonisolated public func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in picking = nil }
    }
    nonisolated public func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in picking = nil; message = error.localizedDescription }
    }

    func exchange(_ data: Data) throws -> [String: Any] {
        struct Packet: Decodable { let phase, session: String; var id, image: String?; var surface: CodexSurface? }
        let p = try JSONDecoder().decode(Packet.self, from: data)
        if p.phase == "stop" {
            for kind in CodexSurface.allCases { slot(kind).finish(session: p.session) }
        } else if let kind = p.surface, let id = p.id {
            let call = CodexSlot.Call(session: p.session, id: id)
            if p.phase == "begin" { slot(kind).begin(call) }
            if p.phase == "end", let owner = [computer, browser].first(where: { $0.contains(call) }) {
                owner.end(call, image: screenshots ? Self.thumbnail(p.image) : nil)
            }
        }
        return ["screenshots": screenshots, "computer": computer.frame != nil, "browser": browser.frame != nil]
    }

    private static func thumbnail(_ encoded: String?) -> CGImage? {
        guard let encoded, let data = Data(base64Encoded: encoded),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              ["public.png","public.jpeg","org.webmproject.webp"].contains(CGImageSourceGetType(source) as String? ?? "") else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1280,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }
}

struct CodexPreviewStage: View {
    let preview: CodexPreview
    var body: some View {
        GeometryReader { geo in
            let both = preview.computer.frame != nil && preview.browser.frame != nil
            HStack(spacing: 14) {
                ForEach(CodexSurface.allCases, id: \.self) { kind in
                    let slot = preview.slot(kind)
                    if let image = slot.frame {
                        VStack(spacing: 0) {
                            PaneBar {
                                PaneTitle(title: preview.heading(kind),
                                          icon: kind == .computer ? "macwindow" : "globe")
                            }
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.black)
                        }
                        .frame(width: min(860, geo.size.width * (both ? 0.46 : 0.68)), height: min(560, geo.size.height * 0.56))
                        .background(.regularMaterial)
                        .clipShape(.rect(cornerRadius: 14))
                        .shadow(color: .black.opacity(0.20), radius: 18, y: 8)
                        .onAppear { slot.appeared() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 54)
        }
        .allowsHitTesting(false)
    }
}
#endif
