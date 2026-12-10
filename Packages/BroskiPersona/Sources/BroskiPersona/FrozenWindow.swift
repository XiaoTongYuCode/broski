import MapKit
import SwiftUI
import WebKit

// Only capture mounted pages after loading settles. Never start a hidden web
// page to populate a thumbnail. Eviction falls back to a lightweight title card.
@MainActor final class WindowThumbnail {
    private static let cache: NSCache<NSUUID, CGImage> = {
        let cache = NSCache<NSUUID, CGImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private let key = NSUUID()
    var image: CGImage? { Self.cache.object(forKey: key) }

    func store(_ image: CGImage) {
        Self.cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    }

    func capture(_ page: WebPage, size: CGSize) async {
        guard !page.isLoading, size.width > 1, size.height > 1 else { return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            let rect = CGRect(origin: .zero, size: size)
            let data = try await page.exported(as: .image(region: .rect(rect), snapshotWidth: 360))
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 480
                  ] as CFDictionary) else { return }
            store(image)
        } catch { /* Keep the previous preview when navigation interrupts capture. */ }
    }

    func captureMap(_ point: Point) async {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: point.coordinate, latitudinalMeters: 2400, longitudinalMeters: 2400)
        options.size = CGSize(width: 340, height: 220)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
        #if os(macOS)
        if let image = snapshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil) { store(image) }
        #else
        if let image = snapshot.image.cgImage { store(image) }
        #endif
    }
}

extension View {
    func previewThumbnail(_ item: ToolWindow, page: WebPage) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.task(id: page.isLoading) {
                    await item.thumbnail.capture(page, size: geometry.size)
                }
            }
        }
    }
}

struct FrozenWindow: View {
    let item: ToolWindow

    private var icon: String {
        switch item.source {
        case .web: "globe"
        case .markdown: DisplayKind.markdown.icon
        case .content(let kind, _, _): kind.icon
        case .file: "doc"
        }
    }

    private var excerpt: String? {
        switch item.source {
        case .markdown(let text): String(text.prefix(420))
        case .content(let kind, let text, _) where [.code, .text, .markdown, .json, .table].contains(kind):
            String(text.prefix(420))
        case .web(let url): (item.lastURL ?? url).host
        default: nil
        }
    }

    var body: some View {
        GeometryReader { bounds in
            let bar = min(27, bounds.size.height * 0.23)
            VStack(spacing: 0) {
                Label(item.title, systemImage: icon)
                    .font(.system(size: min(12, bar * 0.49), weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: bar)
                Group {
                    if let image = item.thumbnail.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else if let forecast = item.lastForecast {
                        Text("\(Int(forecast.result.current.temperature_2m.rounded()))°")
                            .font(.largeTitle).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else if let excerpt {
                        Text(excerpt).font(.caption.monospaced()).padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        Image(systemName: icon).resizable().scaledToFit()
                            .padding(bounds.size.height * 0.19).foregroundStyle(.secondary)
                    }
                }
                .frame(width: bounds.size.width, height: max(0, bounds.size.height - bar))
                .background(Color.secondary.opacity(0.08)).clipped()
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
