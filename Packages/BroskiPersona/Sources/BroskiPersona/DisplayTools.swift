import Foundation

struct DisplayCommand: Decodable {
    let action: String
    var id: UUID?
    var kind: String?
    var content: String?
    var title: String?
    var language: String?
    var seconds: Int?
    var zoom: Double?
    var placement: String?
}

struct DisplayError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension ToolWindows {
    func setLifetime(_ item: ToolWindow, seconds: Int) throws {
        guard (0...86400).contains(seconds) else { throw DisplayError("seconds must be 0...86400") }
        item.expiryTask?.cancel()
        item.expiryTask = nil
        item.expiresAt = nil
        guard seconds > 0 else { return }
        item.expiresAt = Date().addingTimeInterval(Double(seconds))
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        let id = item.id
        item.expiryTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.close(id)
        }
    }

    private var kinds: [String: DisplayKind] {
        Dictionary(uniqueKeysWithValues: DisplayKind.allCases.map { (String(describing: $0), $0) })
    }

    func displayState() -> [String: Any] {
        let orbit = WindowOrbit(size: .zero, count: count, index: index, placement: placement, zoom: current?.zoom ?? 1)
        let visible = Set(orbit.expanded ? [index] : orbit.visible)
        let now = Date()
        let rows: [[String: Any]] = items.enumerated().map { offset, item in
            let kind: String
            switch item.source {
            case .file: kind = "file"
            case .web: kind = "web"
            case .markdown: kind = "markdown"
            case .content(let type, _, _): kind = String(describing: type)
            }
            var row: [String: Any] = [
                "id": item.id.uuidString, "position": offset + 1, "title": String(item.title.prefix(120)),
                "kind": kind, "editable": item.managed, "selected": selected == item.id, "visible": visible.contains(offset),
                "zoom": item.zoom, "remainingSeconds": 0
            ]
            if let end = item.expiresAt {
                row["expiresAt"] = end.ISO8601Format()
                row["remainingSeconds"] = max(1, Int(ceil(end.timeIntervalSince(now))))
            }
            return row
        }
        return ["windows": rows, "placement": placement.rawValue.lowercased(), "full": orbit.expanded,
                "defaultSeconds": defaultDisplaySeconds, "observedAt": now.ISO8601Format()]
    }

    @discardableResult
    func performDisplay(_ cmd: DisplayCommand) throws -> [String: Any] {
        if let seconds = cmd.seconds, !(0...86400).contains(seconds) { throw DisplayError("seconds must be 0...86400") }
        if let zoom = cmd.zoom, !zoom.isFinite || !(0.65...4).contains(zoom) { throw DisplayError("zoom must be 0.65...4") }
        let place = WindowPlacement.allCases.first { $0.rawValue.lowercased() == cmd.placement }
        if cmd.placement != nil && place == nil { throw DisplayError("Use left, below or right") }
        func target() throws -> ToolWindow {
            guard let item = items.first(where: { $0.id == cmd.id }) else {
                throw DisplayError("Window missing or expired. Read the current state and use its ID.")
            }
            return item
        }
        switch cmd.action {
        case "state": break
        case "open", "update":
            let old = cmd.action == "update" ? try target() : nil
            if let old, !old.managed { throw DisplayError("Update a DSH-created display or open a new window.") }
            let kind = cmd.kind ?? "markdown"
            let value = cmd.content ?? ""
            let duration = cmd.seconds ?? defaultDisplaySeconds
            guard (0...86400).contains(duration) else { throw DisplayError("Invalid default duration") }
            let item: ToolWindow
            if kind == "web" {
                guard value.lowercased().hasPrefix("https://"), let url = Self.webURL(value) else {
                    throw DisplayError("Provide an HTTPS website address")
                }
                item = installDisplay(.web(url), title: cmd.title ?? old?.title ?? url.host ?? "Web", replacing: old)
            } else {
                guard let type = kinds[kind] else { throw DisplayError("Unknown display kind") }
                let title = cmd.title ?? old?.title ?? (type == .weather || type == .map ? value : type.rawValue)
                item = installDisplay(.content(type, value, cmd.language ?? ""), title: title, replacing: old)
            }
            if old == nil || cmd.seconds != nil { try setLifetime(item, seconds: duration) }
            if let zoom = cmd.zoom { item.zoom = zoom }
            if let place { placement = place }
        case "focus":
            let item = try target()
            select(item.id)
            if let zoom = cmd.zoom { setZoom(zoom) }
            if let place { placement = place }
            if let seconds = cmd.seconds { try setLifetime(item, seconds: seconds) }
        case "lifetime":
            guard let seconds = cmd.seconds else { throw DisplayError("Supply seconds") }
            try setLifetime(target(), seconds: seconds)
        case "close": close(try target().id)
        case "next": move(by: 1)
        case "previous": move(by: -1)
        default: throw DisplayError("Unknown window action")
        }
        return displayState()
    }
}
