import Foundation
import IOSurface
import Security

/// Клиент SPICE для unix-сокета QEMU с 3D. Кадры не копируются через процессор:
/// сервер присылает номер IOSurface, а мы сообщаем, когда её можно перерисовывать.
public final class SpiceClient: GuestDisplay, @unchecked Sendable {
    public struct Handler {
        public var surface: (IOSurfaceRef, _ width: Int, _ height: Int) -> Void
        /// Изменилась область. done вызывается, когда поверхность прочитана.
        public var draw: (_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ done: @escaping @Sendable () -> Void) -> Void
        public var cursor: (RFBClient.Cursor) -> Void
        public init(surface: @escaping (IOSurfaceRef, Int, Int) -> Void,
                    draw: @escaping (Int, Int, Int, Int, @escaping @Sendable () -> Void) -> Void,
                    cursor: @escaping (RFBClient.Cursor) -> Void) {
            self.surface = surface; self.draw = draw; self.cursor = cursor
        }
    }

    enum Kind: UInt8 { case main = 1, display, inputs, cursor }

    private let handler: Handler
    private let main: Channel
    private let lock = NSLock()
    private var channels: [Kind: Channel] = [:]
    private var closed = false
    private var buttons: UInt8 = 0
    private var cursors: [UInt64: RFBClient.Cursor] = [:]   // только в потоке курсора

    public init(socket path: String, handler: Handler) throws {
        self.handler = handler
        main = try Channel(path, kind: .main, session: 0)
        channels[.main] = main
        main.run { [weak self] type, body in
            guard let self else { return }
            switch type {
            case 103:   // INIT
                guard body.count >= 4 else { return }
                main.send(104)                              // ATTACH_CHANNELS
                main.send(105, le16(2))                     // мышь в абсолютных координатах
                main.send(106, le32(10))                    // AGENT_START: без него сервер отбрасывает размер окна
                let session = body.u32(0)
                for kind in [Kind.display, .inputs, .cursor] { try open(path, kind, session) }
            case 105 where body.count >= 4:                 // MOUSE_MODE: поддерживаемые, текущий
                if body.u16(0) & 2 != 0, body.u16(2) != 2 { main.send(105, le16(2)) }
            default: break
            }
        }
    }

    private func open(_ path: String, _ kind: Kind, _ session: UInt32) throws {
        let c = try Channel(path, kind: kind, session: session)
        let stop = lock.withLock { () -> Bool in channels[kind] = c; return closed }
        if stop { c.close(); return }
        switch kind {
        case .display:
            // Кэш картинок не нужен: в режиме GL по каналу идут только номера поверхностей.
            c.send(101, Data([0]) + le64(0) + Data([0]) + le32(0))
            c.run { [weak self, weak c] type, body in
                guard let self, let c else { return }
                switch type {
                case 320:   // GL_SCANOUT_UNIX, дескриптор приходит следом
                    let fd = try c.readDescriptor()
                    guard fd >= 0 else { return }
                    defer { Darwin.close(fd) }
                    guard body.count >= 20, let surface = Self.surface(fd) else { debugLog("scanout без поверхности"); return }
                    debugLog("scanout \(body.u32(0))x\(body.u32(4)) id \(IOSurfaceGetID(surface))")
                    handler.surface(surface, Int(body.u32(0)), Int(body.u32(4)))
                case 321 where body.count >= 16:   // GL_DRAW
                    handler.draw(Int(body.u32(0)), Int(body.u32(4)), Int(body.u32(8)), Int(body.u32(12))) { [weak c] in c?.send(104) }
                default: break
                }
            }
        case .cursor:
            c.run { [weak self] type, body in
                switch type {
                case 101: self?.cursor(body, at: 9, visible: body.count > 8 && body[8] != 0)
                case 103: self?.cursor(body, at: 5, visible: body.count > 4 && body[4] != 0)
                case 105: self?.hideCursor()
                case 108: self?.cursors.removeAll()
                default: break
                }
            }
        default: c.run { _, _ in }
        }
    }

    /// По каналу дескриптора приходит только номер глобальной IOSurface.
    private static func surface(_ fd: Int32) -> IOSurfaceRef? {
        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        // Номер уже прочитан или поверхность освобождена: остаётся прежняя. Ждать нельзя, встанет весь экран.
        guard poll(&ready, 1, 0) == 1, ready.revents & Int16(POLLIN | POLLHUP) == Int16(POLLIN) else { return nil }
        var id: IOSurfaceID = 0
        guard Darwin.read(fd, &id, 4) == 4 else { return nil }
        return IOSurfaceLookup(id)
    }

    private func hideCursor() {
        handler.cursor(.init(width: 0, height: 0, hotX: 0, hotY: 0, bgra: Data(), premultiplied: true))
    }

    private func cursor(_ d: Data, at start: Int, visible: Bool) {
        guard visible, d.count >= start + 2 else { hideCursor(); return }
        let flags = d.u16(start)
        guard flags & 1 == 0, d.count >= start + 19 else { return }
        let id = UInt64(d.u32(start + 2)) | UInt64(d.u32(start + 6)) << 32
        if flags & 4 != 0 { if let old = cursors[id] { handler.cursor(old) }; return }
        let w = Int(d.u16(start + 11)), h = Int(d.u16(start + 13))
        let from = start + 19, size = w * h * 4
        // ALPHA = 0; монохромные указатели драйвер сам переводит в цветные.
        guard d[start + 10] == 0, w <= 512, h <= 512, d.count >= from + size else { return }
        let c = RFBClient.Cursor(width: w, height: h, hotX: Int(d.u16(start + 15)), hotY: Int(d.u16(start + 17)),
                                 bgra: d.subdata(in: from..<(from + size)), premultiplied: false)
        if flags & 2 != 0 { if cursors.count > 256 { cursors.removeAll() }; cursors[id] = c }
        handler.cursor(c)
    }

    private func channel(_ kind: Kind) -> Channel? { lock.withLock { channels[kind] } }

    // MARK: Ввод

    /// Код набора 1; у расширенных клавиш установлен бит 0x80, SPICE ждёт префикс E0.
    static func scancode(_ code: UInt32, down: Bool) -> UInt32 {
        let key = (code & 0x7f) | (down ? 0 : 0x80)
        return code & 0x80 != 0 ? 0xE0 | key << 8 : key
    }
    public func key(_ code: UInt32, down: Bool) {
        channel(.inputs)?.send(down ? 101 : 102, le32(Self.scancode(code, down: down)))
    }
    public func pointer(x: Int, y: Int, buttons new: UInt8) {
        guard let inputs = channel(.inputs) else { return }
        let old = lock.withLock { () -> UInt8 in let o = buttons; buttons = new; return o }
        let state = le16(UInt16(new & 7))
        inputs.send(112, le32(UInt32(clamping: x)) + le32(UInt32(clamping: y)) + state + Data([0]))
        for (bit, button) in [(UInt8(1), UInt8(1)), (2, 2), (4, 3), (8, 4), (16, 5)] where (old ^ new) & bit != 0 {
            inputs.send(new & bit != 0 ? 113 : 114, Data([button]) + state)
        }
    }
    public func requestSize(width: Int, height: Int) {
        // VDAgentMonitorsConfig: сервер передаёт её видеокарте, агент SPICE в Windows не нужен.
        let config = [1, 0, height, width, 32, 0, 0].reduce(Data()) { $0 + le32(UInt32($1)) }
        channel(.main)?.send(107, le32(1) + le32(2) + le64(0) + le32(UInt32(config.count)) + config)
    }
    public func close() {
        lock.withLock { closed = true; return Array(channels.values) }.forEach { $0.close() }
    }

    // MARK: Канал

    final class Channel: @unchecked Sendable {
        private let fd: Int32
        private let kind: Kind
        private let queue = DispatchQueue(label: "okno.spice.write", qos: .userInteractive)
        private var isOpen = true   // только на queue
        private var window = 0, received = 0   // только в потоке чтения

        init(_ path: String, kind: Kind, session: UInt32) throws {
            fd = try UnixSocket.connect(path)
            self.kind = kind
            do { try link(session) } catch { Darwin.close(fd); throw error }
        }

        private func link(_ session: UInt32) throws {
            // Общие возможности: выбор входа, вход по билету, короткий заголовок.
            let own: UInt32 = kind == .display ? 1 << 1 | 1 << 7 : 0   // MONITORS_CONFIG, GL_SCANOUT
            let body = le32(session) + Data([kind.rawValue, 0]) + le32(1) + le32(1) + le32(18) + le32(0b1011) + le32(own)
            try write(Data("REDQ".utf8) + le32(2) + le32(2) + le32(UInt32(body.count)) + body)
            let head = try read(16)
            guard head.prefix(4) == Data("REDQ".utf8), head.u32(12) >= 178, head.u32(12) < 65536 else { throw OknoError("SPICE: неизвестный ответ") }
            let reply = try read(Int(head.u32(12)))
            guard reply.u32(0) == 0 else { throw OknoError("SPICE: соединение отклонено (\(reply.u32(0)))") }
            let count = Int(reply.u32(166)), offset = Int(reply.u32(174))
            guard count > 0, reply.count >= offset + 4, reply.u32(offset) & 0b1011 == 0b1011 else { throw OknoError("SPICE: сервер слишком старый") }
            try write(le32(1) + Self.emptyTicket(reply.subdata(in: 4..<166)))
            let result = try read(4).u32(0)
            guard result == 0 else { throw OknoError("SPICE: вход отклонён (\(result))") }
        }

        /// Пароля нет, но сервер всё равно ждёт билет, зашифрованный его ключом.
        private static func emptyTicket(_ der: Data) throws -> Data {
            var error: Unmanaged<CFError>?
            // Ключ приходит в обёртке SubjectPublicKeyInfo: у RSA-1024 заголовок 22 байта.
            guard let key = SecKeyCreateWithData(der.dropFirst(22) as CFData,
                                                 [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, &error),
                  let ticket = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA1, Data([0]) as CFData, &error) as Data?,
                  ticket.count == 128 else { throw OknoError("SPICE: не удалось зашифровать билет") }
            return ticket
        }

        func run(_ body: @escaping (Int, Data) throws -> Void) {
            let thread = Thread { [self] in
                do {
                    while true {
                        let head = try read(6)
                        let type = Int(head.u16(0)), data = try read(Int(head.u32(2)))
                        switch type {
                        case 3 where data.count >= 8:   // SET_ACK
                            window = Int(data.u32(4)); received = 0
                            send(1, data.prefix(4))
                            continue
                        case 4 where data.count >= 12: send(3, data.prefix(12))   // PING
                        case 1...100: break
                        default: try body(type, data)
                        }
                        received += 1
                        if window > 0, received >= window { received = 0; send(2) }
                    }
                } catch {}
                queue.sync { isOpen = false; Darwin.close(fd) }
            }
            thread.name = "okno.spice.\(kind)"
            thread.qualityOfService = .userInteractive
            thread.stackSize = 1 << 20
            thread.start()
        }

        func send(_ type: UInt16, _ body: Data = Data()) {
            let message = le16(type) + le32(UInt32(body.count)) + body
            queue.async { [self] in if isOpen { try? write(message) } }
        }
        func close() { queue.async { [self] in if isOpen { shutdown(fd, SHUT_RDWR) } } }

        private func write(_ data: Data) throws {
            var done = 0
            while done < data.count {
                let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + done, data.count - done) }
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw OknoError("SPICE: соединение закрыто") }
                done += n
            }
        }
        private func read(_ count: Int) throws -> Data {
            guard count >= 0, count <= 1 << 28 else { throw OknoError("SPICE: неверная длина") }
            var data = Data(count: count), done = 0
            while done < count {
                let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + done, count - done) }
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw OknoError("SPICE: соединение закрыто") }
                done += n
            }
            return data
        }

        /// Один байт с дескриптором SCM_RIGHTS; -1, если сервер ничего не приложил.
        func readDescriptor() throws -> Int32 {
            var byte: UInt8 = 0
            var control = [UInt8](repeating: 0, count: 64)
            return try withUnsafeMutablePointer(to: &byte) { b in
                var io = iovec(iov_base: b, iov_len: 1)
                return try withUnsafeMutablePointer(to: &io) { io in
                    try control.withUnsafeMutableBytes { c in
                        var m = msghdr()
                        m.msg_iov = io; m.msg_iovlen = 1
                        m.msg_control = c.baseAddress; m.msg_controllen = socklen_t(c.count)
                        var n = recvmsg(fd, &m, 0)
                        while n < 0 && errno == EINTR { n = recvmsg(fd, &m, 0) }
                        guard n == 1 else { throw OknoError("SPICE: соединение закрыто") }
                        // cmsghdr: длина, уровень, тип (по 4 байта), затем дескриптор.
                        guard m.msg_controllen >= 16, c.load(fromByteOffset: 4, as: Int32.self) == SOL_SOCKET,
                              c.load(fromByteOffset: 8, as: Int32.self) == SCM_RIGHTS else { return -1 }
                        return c.load(fromByteOffset: 12, as: Int32.self)
                    }
                }
            }
        }
    }
}

func le16(_ v: UInt16) -> Data { Data([UInt8(v & 255), UInt8(v >> 8)]) }
func le32(_ v: UInt32) -> Data { Data((0..<4).map { UInt8(v >> ($0 * 8) & 255) }) }
func le64(_ v: UInt64) -> Data { Data((0..<8).map { UInt8(v >> ($0 * 8) & 255) }) }
extension Data {
    func u16(_ i: Int) -> UInt16 { UInt16(self[startIndex + i]) | UInt16(self[startIndex + i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(self[startIndex + i + $1]) << UInt32($1 * 8) } }
}
