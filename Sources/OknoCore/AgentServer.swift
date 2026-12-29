import Foundation
import Network

/// Принимает подключения агента из Windows. Слушает только 127.0.0.1:
/// QEMU сам переводит туда адрес 10.0.2.2 гостевой сети. Всё выполняется на главной очереди.
public final class AgentServer {
    /// OKNO_PORT нужен, чтобы проверять новую сборку рядом с работающей.
    public static let defaultPort = ProcessInfo.processInfo.environment["OKNO_PORT"].flatMap(UInt16.init) ?? 47811

    public final class Link {
        let connection: NWConnection
        var buffer = Data()
        public internal(set) var token: String?
        init(_ connection: NWConnection) { self.connection = connection }

        public func send(_ message: [String: Any], done: (() -> Void)? = nil) {
            guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
            connection.send(content: data + Data([10]), completion: .contentProcessed { _ in done?() })
        }
        public func close() { connection.cancel() }
    }

    /// Возвращает true, если ключ принадлежит работающей машине.
    public var authorize: (String) -> Bool = { _ in false }
    public var received: (Link, [String: Any]) -> Void = { _, _ in }
    public var disconnected: (Link) -> Void = { _ in }
    public var failed: (String) -> Void = { _ in }
    private var listener: NWListener?
    private let port: UInt16

    public init(port: UInt16 = AgentServer.defaultPort) { self.port = port }

    public func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.stateUpdateHandler = { [weak self] in
            if case .failed(let error) = $0 { self?.failed(error.localizedDescription) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }
    public func stop() { listener?.cancel() }
    public static var time: [String: Any] { ["t": "time", "ms": (Date().timeIntervalSince1970 * 1000).rounded()] }

    private func accept(_ connection: NWConnection) {
        let link = Link(connection)
        connection.stateUpdateHandler = { [weak self, link] state in
            switch state {
            case .failed: link.connection.cancel()
            case .cancelled:
                link.connection.stateUpdateHandler = nil
                if link.token != nil { self?.disconnected(link) }
            default: break
            }
        }
        connection.start(queue: .main)
        // Кто не представился за 5 секунд, отключается.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if link.token == nil { link.close() } }
        receive(link)
    }

    private func receive(_ link: Link) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { [weak self] data, _, end, error in
            guard let self else { return }
            if let data { link.buffer.append(data) }
            while let newline = link.buffer.firstIndex(of: 10) {
                let line = Data(link.buffer[link.buffer.startIndex..<newline])
                link.buffer = Data(link.buffer[(newline + 1)...])
                guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if link.token == nil {
                    // Служба Windows сверяет часы.
                    if message["t"] as? String == "time", let token = message["token"] as? String, self.authorize(token) {
                        link.send(Self.time)
                        return
                    }
                    guard message["t"] as? String == "hello", let token = message["token"] as? String,
                          self.authorize(token) else { link.close(); return }
                    link.token = token
                }
                self.received(link, message)
            }
            if end || error != nil || link.buffer.count > (link.token == nil ? 4096 : 32 << 20) { link.close(); return }
            self.receive(link)
        }
    }
}
