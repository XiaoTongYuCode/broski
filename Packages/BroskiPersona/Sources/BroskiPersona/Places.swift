import Foundation
import MapKit
import SwiftUI

struct Point: Hashable, Sendable {
    let lat: Double
    let lon: Double
    var name = ""
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var label: String { String(format: "%.5f, %.5f", lat, lon) }
    init?(_ lat: Double, _ lon: Double, _ name: String = "") {
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        self.lat = lat
        self.lon = lon
        self.name = name
    }
    static func parse(_ input: String) -> Point? {
        let parts = input.split(whereSeparator: { ",， ".contains($0) })
        guard parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]) else { return nil }
        return Point(a, b)
    }
}

struct Geography: Sendable {
    var pins = [Point]()
    var paths = [[Point]]()

    static func read(_ text: String) throws -> Geography {
        let data = Data(text.utf8)
        var g = Geography()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).first == "<" {
            let parser = XMLParser(data: data)
            let delegate = TrackReader()
            parser.delegate = delegate
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw PreviewError("无法读取 GPX 或 KML") }
            delegate.finish()
            g = delegate.geo
        } else {
            func visit(_ object: [String: Any], _ name: String = "") {
                let title = (object["properties"] as? [String: Any])?["name"] as? String ?? name
                for key in ["features", "geometries"] {
                    (object[key] as? [[String: Any]])?.forEach { visit($0, title) }
                }
                if let geometry = object["geometry"] as? [String: Any] { visit(geometry, title) }
                func point(_ a: [Double]) -> Point? { a.count >= 2 ? Point(a[1], a[0], title) : nil }
                func line(_ a: [[Double]]) { g.paths.append(a.compactMap(point)) }
                let c = object["coordinates"]
                switch object["type"] as? String {
                case "Point": if let p = point(c as? [Double] ?? []) { g.pins.append(p) }
                case "MultiPoint": g.pins += (c as? [[Double]] ?? []).compactMap(point)
                case "LineString": line(c as? [[Double]] ?? [])
                case "Polygon", "MultiLineString": (c as? [[[Double]]] ?? []).forEach(line)
                case "MultiPolygon": (c as? [[[[Double]]]] ?? []).joined().forEach(line)
                default: break
                }
            }
            visit(try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:])
        }
        g.paths.removeAll { $0.count < 2 }
        guard !g.pins.isEmpty || !g.paths.isEmpty else { throw PreviewError("没有可显示的坐标或路线") }
        guard g.pins.count <= 500, g.paths.count <= 500, g.paths.reduce(0, { $0 + $1.count }) <= 50000 else {
            throw PreviewError("请简化地图至 500 个标记、500 条线和 50,000 个路径点以内")
        }
        return g
    }
}

private final class TrackReader: NSObject, XMLParserDelegate {
    var geo = Geography()
    var line = [Point]()
    var buffer = ""
    func finish() {
        if line.count == 1 { geo.pins += line } else if !line.isEmpty { geo.paths.append(line) }
        line = []
    }
    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes a: [String: String]
    ) {
        buffer = ""
        guard let lat = Double(a["lat"] ?? ""), let lon = Double(a["lon"] ?? ""), let p = Point(lat, lon) else {
            return
        }
        if elementName == "wpt" { geo.pins.append(p) }
        if ["trkpt", "rtept"].contains(elementName) { line.append(p) }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
    ) {
        if elementName == "coordinates" {
            for pair in buffer.split(whereSeparator: \.isWhitespace) {
                let v = pair.split(separator: ",")
                if v.count >= 2, let x = Double(v[0]), let y = Double(v[1]), let p = Point(y, x) { line.append(p) }
            }
        }
        if ["trkseg", "rte", "coordinates"].contains(elementName) { finish() }
    }
}

enum Places {
    static func fetch<T: Decodable & Sendable>(_ base: String, _ params: [String: String]) async throws -> T {
        var url = URLComponents(string: base)!
        url.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await URLSession.shared.data(
            for: URLRequest(url: url.url!, timeoutInterval: 18))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PreviewError("服务暂时不可用，请稍后重试") }
        return try JSONDecoder().decode(T.self, from: data)
    }
    @MainActor static func search(_ query: String) async throws -> [Point] {
        if let p = Point.parse(query) { return [p] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let result = try? await MKLocalSearch(request: request).start() {
            let points = result.mapItems.prefix(8).compactMap { item in
                let c = item.location.coordinate
                return Point(c.latitude, c.longitude, item.name ?? query)
            }
            if !points.isEmpty { return points }
        }
        try Task.checkCancellation()
        struct Matches: Decodable {
            struct City: Decodable {
                let latitude, longitude: Double
                let name: String
                let country, admin1: String?
            }
            let results: [City]?
        }
        let cities: Matches = try await fetch(
            "https://geocoding-api.open-meteo.com/v1/search", ["name": query, "language": "zh", "count": "8"])
        let points = (cities.results ?? []).compactMap {
            Point(
                $0.latitude, $0.longitude,
                [$0.name, $0.admin1, $0.country].compactMap { $0 }.joined(separator: " · "))
        }
        guard !points.isEmpty else { throw PreviewError("没有找到地点，请补充城市或输入纬度、经度") }
        return points
    }
}

struct PlacePane: View {
    let item: ToolWindow
    let kind: DisplayKind
    let query: String
    private var matches: [Point] { item.matches }
    @State private var geo: Geography?
    @State private var error: String?
    @State private var retry = 0
    var body: some View {
        Group {
            if let error {
                ContentUnavailableView("暂时无法展示", systemImage: kind.icon, description: Text(error))
            } else if let geo {
                MapCanvas(geo: geo).id(retry)
            } else if let p = item.place {
                if kind == .weather {
                    WeatherPane(item: item, point: p, retry: retry).id(p)
                } else {
                    MapCanvas(geo: Geography(pins: [p])).id(p).id(retry)
                        .task(id: p) { await item.thumbnail.captureMap(p) }
                        .overlay(alignment: .bottom) {
                            Text([p.name, p.label].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption.monospacedDigit()).lineLimit(1).textSelection(.enabled)
                                .panePill().padding(.horizontal, 65).padding(.bottom, 12)
                        }
                }
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                PaneBar {
                    PaneTitle(title: item.title, icon: kind.icon)
                    if matches.count > 1 {
                        Menu("切换地点") {
                            ForEach(matches, id: \.self) { p in
                                Button(p.name + " · " + p.label) { item.place = p }
                            }
                        }.menuStyle(.borderlessButton).fixedSize().panePill()
                    }
                    if let p = item.place {
                        Link(
                            destination: URL(
                                string: "https://maps.apple.com/?ll=\(p.lat),\(p.lon)&q=\(p.lat),\(p.lon)")!
                        ) { Image(systemName: "arrow.up.right.square").panePill() }.help("打开地图")
                            .accessibilityLabel("打开地图")
                    }
                    Button {
                        retry += 1
                    } label: {
                        Image(systemName: "arrow.clockwise").panePill()
                    }.help("刷新")
                }
            }.task(id: retry) {
                error = nil
                do {
                    if kind == .geo {
                        geo = try await Task.detached { [query] in try Geography.read(query) }.value
                    } else if matches.isEmpty {
                        let found = try await Places.search(query)
                        try Task.checkCancellation()
                        item.matches = found
                        if item.place == nil { item.place = found.first }
                    }
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
    }
}

private struct MapCanvas: View {
    let geo: Geography

    private var initialPosition: MapCameraPosition {
        guard geo.paths.isEmpty, geo.pins.count == 1, let pin = geo.pins.first else { return .automatic }
        return .region(
            MKCoordinateRegion(center: pin.coordinate, latitudinalMeters: 2400, longitudinalMeters: 2400))
    }

    var body: some View {
        Map(initialPosition: initialPosition) {
            ForEach(geo.pins.indices, id: \.self) { i in
                Marker(
                    geo.pins[i].name.isEmpty ? geo.pins[i].label : geo.pins[i].name,
                    coordinate: geo.pins[i].coordinate)
            }
            ForEach(geo.paths.indices, id: \.self) { i in
                MapPolyline(coordinates: geo.paths[i].map(\.coordinate)).stroke(.blue, lineWidth: 4)
            }
        }.mapControls {
            MapCompass()
            MapScaleView()
            #if os(macOS)
                MapZoomStepper()
            #endif
        }
    }
}
