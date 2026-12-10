import AVKit
import ImageIO
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import WebKit
#if os(macOS)
import QuickLookUI
#endif

struct WindowContent: View {
    let item: ToolWindow
    let selected: Bool

    @ViewBuilder var body: some View {
        switch item.source {
        case .web(let url):
            BrowserPane(item: item, initial: url)
        case .markdown(let text):
            ReadingPane(source: text)
        case .file(let file):
            let url = file.url
            let type = UTType(filenameExtension: url.pathExtension)
            if type?.conforms(to: .movie) == true {
                MoviePane(item: item, url: url, selected: selected)
            } else if type?.conforms(to: .image) == true {
                PicturePane(item: item, url: url)
            } else if ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) {
                TextFilePane(item: item, url: url)
            } else {
                DocumentPane(url: url)
                    .task(id: url) {
                        guard url.pathExtension.lowercased() == "pdf" else { return }
                        let ratio = await Task.detached { () -> Double? in
                            guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
                            let box = page.getBoxRect(.cropBox)
                            guard box.width > 0, box.height > 0 else { return nil }
                            return page.rotationAngle % 180 == 0 ? box.width / box.height : box.height / box.width
                        }.value
                        if let ratio, !Task.isCancelled { item.aspect = ratio }
                    }
            }
        }
    }
}

private struct PicturePane: View {
    let item: ToolWindow
    let url: URL
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if failed {
                ContentUnavailableView("Cannot open image", systemImage: "photo")
            } else { ProgressView() }
        }
        .task(id: url) {
            let result = await Task.detached(priority: .userInitiated) { [url] () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2560
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            if let result { item.aspect = Double(result.width) / Double(result.height) }
            image = result
            failed = result == nil
        }
    }
}

private struct MoviePane: View {
    let item: ToolWindow
    let url: URL
    let selected: Bool
    @State private var player: AVPlayer?

    @ViewBuilder private var playbackView: some View {
        #if os(macOS)
        NativePlayer(player: player)
        #else
        VideoPlayer(player: player)
        #endif
    }

    var body: some View {
        playbackView
            .onAppear {
                guard player == nil else { return }
                let next = AVPlayer(url: url)
                if item.playbackTime > 0 {
                    next.seek(to: CMTime(seconds: item.playbackTime, preferredTimescale: 600))
                }
                player = next
            }
            .task(id: url) {
                let asset = AVURLAsset(url: url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                      let (size, transform) = try? await track.load(.naturalSize, .preferredTransform),
                      !Task.isCancelled else { return }
                let bounds = CGRect(origin: .zero, size: size).applying(transform)
                if bounds.width > 0, bounds.height > 0 { item.aspect = bounds.width / bounds.height }
            }
            .onChange(of: selected) { _, active in if !active { player?.pause() } }
            .onDisappear {
                player?.pause()
                if let time = player?.currentTime().seconds, time.isFinite { item.playbackTime = time }
                player = nil
            }
    }
}

private struct TextFilePane: View {
    let item: ToolWindow
    let url: URL
    @State private var text: String?
    @State private var error: String?

    var body: some View {
        Group {
            if let text {
                if url.pathExtension.lowercased() == "txt" {
                    ScrollView { Text(text).textSelection(.enabled).padding() }
                } else { ReadingPane(source: text) }
            } else if let error {
                ContentUnavailableView("Cannot read file", systemImage: "doc", description: Text(error))
            } else { ProgressView() }
        }
        .task(id: url) {
            do {
                text = try await Task.detached(priority: .userInitiated) { [url] in
                    try String(contentsOf: url, encoding: .utf8)
                }.value
                if let text { item.aspect = ToolWindow.readingAspect(text) }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ReadingPane: View {
    let source: String
    @State private var lines: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(lines.indices, id: \.self) { i in
                    let line = lines[i]
                    let level = line.prefix(while: { $0 == "#" }).count
                    let body = level > 0 ? String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces) : line
                    Text(LocalizedStringKey(body.hasPrefix("- ") ? "• " + body.dropFirst(2) : body))
                        .font(level == 1 ? .title2.bold() : level > 1 ? .headline : .body)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                }
            }.padding(18)
        }
        .task(id: source) {
            lines = await Task.detached { [source] in source.components(separatedBy: "\n") }.value
        }
    }
}

private struct BrowserPane: View {
    let item: ToolWindow
    let initial: URL
    @State private var page = BrowserLayout.makePage()
    @State private var address = ""
    @State private var failure: String?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if let entry = page.backForwardList.backList.last { failure = nil; page.load(entry) }
                } label: { Image(systemName: "chevron.left") }
                    .disabled(page.backForwardList.backList.isEmpty).help("Back")
                Button {
                    if let entry = page.backForwardList.forwardList.first { failure = nil; page.load(entry) }
                } label: { Image(systemName: "chevron.right") }
                    .disabled(page.backForwardList.forwardList.isEmpty).help("Forward")
                TextField("Website address", text: $address)
                    .textFieldStyle(.roundedBorder).focused($editing)
                    .onSubmit {
                        guard let url = ToolWindows.webURL(address) else {
                            failure = "Enter an HTTP or HTTPS address."
                            return
                        }
                        editing = false
                        failure = nil
                        page.load(url)
                    }
                Button {
                    failure = nil
                    if page.url == nil { page.load(item.lastURL ?? initial) }
                    else { page.reload() }
                } label: { Image(systemName: "arrow.clockwise") }.help("Reload")
                Link(destination: page.url ?? initial) { Image(systemName: "arrow.up.right.square") }
                    .help("Open in default browser")
            }
            .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 6)
            WebView(page)
                .overlay(alignment: .top) {
                    if page.isLoading { ProgressView(value: page.estimatedProgress).progressViewStyle(.linear) }
                    if let failure {
                        Text(failure).font(.callout).padding(10).background(.regularMaterial)
                    }
                }
        }
        .onChange(of: page.url) { _, url in
            guard let url else { return }
            item.lastURL = url
            if !editing { address = url.absoluteString }
        }
        .onChange(of: page.title) { _, title in if !title.isEmpty { item.title = title } }
        .task {
            let url = item.lastURL ?? initial
            address = url.absoluteString
            item.browser = page
            if page.url == nil { page.load(url) }
            do {
                for try await _ in page.navigations { failure = nil }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .onDisappear {
            if item.browser === page { item.browser = nil }
            page.stopLoading()
        }
    }
}

#if os(macOS)
private struct NativePlayer: NSViewRepresentable {
    let player: AVPlayer?
    // AVPlayerView enforces a minimum control height. Give it a logical
    // canvas of that size and scale the entire canvas into compact previews.
    final class Host: NSView {
        let video = AVPlayerView()
        override init(frame: NSRect) {
            super.init(frame: frame)
            video.controlsStyle = .floating
            video.videoGravity = .resizeAspect
            addSubview(video)
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            let size = frame.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = max(1, 320 / size.width, 170 / size.height)
            let canvas = CGSize(width: size.width * scale, height: size.height * scale)
            if bounds.size != canvas { setBoundsSize(canvas) }
            if video.frame != bounds { video.frame = bounds }
        }
    }

    func makeNSView(context: Context) -> Host { Host(frame: .zero) }
    func updateNSView(_ view: Host, context: Context) {
        if view.video.player !== player { view.video.player = player }
    }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.video.player = nil }
}

private struct DocumentPane: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}
#else
private struct DocumentPane: UIViewControllerRepresentable {
    let url: URL
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
    func makeCoordinator() -> Source { Source(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let view = QLPreviewController()
        view.dataSource = context.coordinator
        return view
    }
    func updateUIViewController(_ view: QLPreviewController, context: Context) {}
}
#endif
