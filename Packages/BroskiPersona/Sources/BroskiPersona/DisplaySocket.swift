#if os(macOS)
import Foundation
import Network
import Observation

/// One newline-delimited request per local connection. The containing directory is owner-only.
@MainActor @Observable
public final class DisplaySocket {
    private static let controlKey = "localAgentControlEnabled"
    private let defaults: UserDefaults
    public var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Self.controlKey) }
    }
    public private(set) var status = ""
    private var listener: NWListener?
    private var path = ""
    private var lock: Int32 = -1
    private var clients: [UUID: NWConnection] = [:]
    private var timeouts: [UUID: Task<Void, Never>] = [:]

    public convenience init() {
        self.init(defaults: .standard, forceEnabled: ProcessInfo.processInfo.arguments.contains("-BroskiDSH"))
    }

    init(defaults: UserDefaults, forceEnabled: Bool = false) {
        self.defaults = defaults
        self.enabled = forceEnabled || (defaults.object(forKey: Self.controlKey) as? Bool ?? true)
    }

    public func start(_ engine: PersonaEngine) {
        guard listener == nil else { return }
        do {
            let dir = URL.cachesDirectory.appendingPathComponent("BroskiDSH")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard chmod(dir.path, 0o700) == 0 else { throw DisplayError("无法保护本机连接目录") }
            let fd = open(dir.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw DisplayError("无法打开连接锁") }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw DisplayError("另一个 Broski 正在提供窗口工具") }
            lock = fd
            path = dir.appendingPathComponent("ui.sock").path
            guard path.utf8.count < 104 else { throw DisplayError("本机连接路径过长") }
            unlink(path)
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .unix(path: path)
            let server = try NWListener(using: parameters)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready: self.status = "已就绪 · 仅本机"
                    case .failed(let error): self.stop(); self.status = error.localizedDescription
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server, weak engine] connection in
                Task { @MainActor in
                    guard let self, let server, self.listener === server, let engine, self.clients.count < 16 else {
                        connection.cancel(); return
                    }
                    let id = UUID()
                    self.clients[id] = connection
                    self.timeouts[id] = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(6)) } catch { return }
                        self?.finish(id)
                    }
                    connection.start(queue: .global())
                    self.receive(id, Data(), engine)
                }
            }
            server.start(queue: .global())
        } catch { stop(); status = error.localizedDescription }
    }

    private func receive(_ id: UUID, _ prefix: Data, _ engine: PersonaEngine) {
        clients[id]?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] bytes, _, end, error in
            Task { @MainActor in
                guard let self, let connection = self.clients[id] else { return }
                let data = prefix + (bytes ?? Data())
                guard error == nil, data.count <= 1_048_576 else { self.finish(id); return }
                guard let newline = data.firstIndex(of: 10) else {
                    if end { self.finish(id) } else { self.receive(id, data, engine) }
                    return
                }
                let result: [String: Any]
                do {
                    let packet = Data(data[..<newline])
                    struct Envelope: Decodable { let action: String }
                    if try JSONDecoder().decode(Envelope.self, from: packet).action == "codexPreview" {
                        result = try engine.windows.codex.exchange(packet)
                    } else if let reply = try engine.conversation.exchange(packet) { result = reply }
                    else {
                        try engine.handleUI(packet)
                        result = ["state": engine.uiState()]
                    }
                } catch { result = ["error": error.localizedDescription, "state": engine.uiState()] }
                guard var response = try? JSONSerialization.data(withJSONObject: result) else { self.finish(id); return }
                response.append(10)
                connection.send(content: response, completion: .contentProcessed { [weak self] _ in
                    Task { @MainActor in self?.finish(id) }
                })
            }
        }
    }

    private func finish(_ id: UUID) {
        timeouts.removeValue(forKey: id)?.cancel()
        clients.removeValue(forKey: id)?.cancel()
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        for id in Array(clients.keys) { finish(id) }
        if !path.isEmpty { unlink(path); path = "" }
        if lock >= 0 { close(lock); lock = -1 }
        status = ""
    }
}
#endif
