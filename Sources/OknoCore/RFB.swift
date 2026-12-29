import Foundation

/// Клиент VNC (RFB 3.8) для локального unix-сокета QEMU. Кадры приходят без сжатия.
public final class RFBClient: @unchecked Sendable {
    public struct Cursor: Sendable {
        public let width: Int, height: Int, hotX: Int, hotY: Int
        public let bgra: Data
        public let premultiplied: Bool
    }
    public struct Handler {
        public var resized: (Int, Int) -> Void
        /// Указатель действителен только во время вызова; строки идут подряд, BGRA.
        public var pixels: (_ x: Int, _ y: Int, _ w: Int, _ h: Int, UnsafeRawPointer) -> Void
        public var copied: (_ fromX: Int, _ fromY: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Void
        public var frame: () -> Void
        public var cursor: (Cursor) -> Void
        public var closed: () -> Void
        public init(resized: @escaping (Int, Int) -> Void,
                    pixels: @escaping (Int, Int, Int, Int, UnsafeRawPointer) -> Void,
                    copied: @escaping (Int, Int, Int, Int, Int, Int) -> Void,
                    frame: @escaping () -> Void,
                    cursor: @escaping (Cursor) -> Void,
                    closed: @escaping () -> Void) {
            self.resized = resized; self.pixels = pixels; self.copied = copied
            self.frame = frame; self.cursor = cursor; self.closed = closed
        }
    }

    private let fd: Int32
    private let handler: Handler
    private let writeQueue = DispatchQueue(label: "okno.rfb.write")
    private var open = true          // только на writeQueue
    private var width = 0, height = 0 // только в потоке чтения

    public init(socket path: String, handler: Handler) throws {
        fd = try UnixSocket.connect(path)
        self.handler = handler
        let thread = Thread { [self] in
            do { try run() } catch {}
            writeQueue.sync { open = false; Darwin.close(fd) }
            handler.closed()
        }
        thread.qualityOfService = .userInteractive
        thread.stackSize = 1 << 20
        thread.start()
    }

    public func close() { writeQueue.async { [self] in if open { shutdown(fd, SHUT_RDWR) } } }

    // MARK: Ввод

    /// code: скан-код набора 1, для расширенных клавиш с битом 0x80.
    public func key(_ code: UInt32, down: Bool) {
        send(Data([255, 0]) + be16(down ? 1 : 0) + be32(0) + be32(code))
    }
    public func pointer(x: Int, y: Int, buttons: UInt8) {
        send(Data([5, buttons]) + be16(x) + be16(y))
    }
    public func requestSize(width: Int, height: Int) {
        let size = be16(width) + be16(height)
        var message = Data([251, 0]) + size + Data([1, 0])
        message += Data(count: 8) // экран 0 в точке (0, 0)
        message += size + Data(count: 4)
        send(message)
    }

    // MARK: Протокол

    private func run() throws {
        _ = try read(12)
        send(Data("RFB 003.008\n".utf8))
        let count = Int(try read(1)[0])
        guard count > 0, try read(count).contains(1) else { throw OknoError("VNC: нет входа без пароля") }
        send(Data([1]))
        guard try u32() == 0 else { throw OknoError("VNC: вход отклонён") }
        send(Data([1]))
        width = try u16(); height = try u16()
        _ = try read(16)
        _ = try read(Int(try u32()))
        // 32 бита, little-endian, R<<16 G<<8 B: в памяти это BGRA.
        send(Data([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]))
        let encodings: [Int32] = [1, 0, -223, -308, -314, -239, -258]
        send(Data([2, 0]) + be16(encodings.count) + encodings.reduce(Data()) { $0 + be32(UInt32(bitPattern: $1)) })
        handler.resized(width, height)
        request(incremental: false)
        while true {
            switch try read(1)[0] {
            case 0: try update()
            case 1: _ = try read(3); _ = try read(try u16() * 6)
            case 2: break
            case 3: _ = try read(3); _ = try read(Int(try u32()))
            default: throw OknoError("VNC: неизвестное сообщение")
            }
        }
    }

    private func update() throws {
        _ = try read(1)
        var full = false
        for _ in 0..<(try u16()) {
            let x = try u16(), y = try u16(), w = try u16(), h = try u16()
            switch Int32(bitPattern: try u32()) {
            case 0:
                guard x + w <= width, y + h <= height else { throw OknoError("VNC: неверная область") }
                if w * h > 0 { try read(w * h * 4).withUnsafeBytes { handler.pixels(x, y, w, h, $0.baseAddress!) } }
            case 1:
                let sx = try u16(), sy = try u16()
                guard x + w <= width, y + h <= height, sx + w <= width, sy + h <= height else {
                    throw OknoError("VNC: неверная область")
                }
                if w * h > 0 { handler.copied(sx, sy, x, y, w, h) }
            case -223:
                resize(w, h); full = true
            case -308:
                let screens = Int(try read(4)[0])
                _ = try read(screens * 16)
                // y — код результата: ненулевой значит, что размер не изменился.
                if y == 0, w != width || h != height { resize(w, h); full = true }
            case -239:
                var pixels = w * h > 0 ? try read(w * h * 4) : Data()
                let stride = (w + 7) / 8
                let mask = w * h > 0 ? try read(stride * h) : Data()
                for row in 0..<h { for col in 0..<w {
                    let on = mask[row * stride + col / 8] & (0x80 >> UInt8(col % 8)) != 0
                    let i = (row * w + col) * 4
                    if on { pixels[i + 3] = 255 } else { pixels.replaceSubrange(i..<(i + 4), with: [0, 0, 0, 0]) }
                } }
                handler.cursor(Cursor(width: w, height: h, hotX: x, hotY: y, bgra: pixels, premultiplied: true))
            case -314:
                guard try u32() == 0 else { throw OknoError("VNC: неизвестный курсор") }
                handler.cursor(Cursor(width: w, height: h, hotX: x, hotY: y,
                                      bgra: w * h > 0 ? try read(w * h * 4) : Data(), premultiplied: false))
            case -258: break
            default: throw OknoError("VNC: неизвестная кодировка")
            }
        }
        handler.frame()
        request(incremental: !full)
    }

    private func resize(_ w: Int, _ h: Int) {
        width = w; height = h
        handler.resized(w, h)
    }

    private func request(incremental: Bool) {
        send(Data([3, incremental ? 1 : 0]) + be16(0) + be16(0) + be16(width) + be16(height))
    }

    private func read(_ count: Int) throws -> Data {
        guard count >= 0, count <= 1 << 28 else { throw OknoError("VNC: неверная длина") }
        var data = Data(count: count)
        var done = 0
        while done < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + done, count - done) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw OknoError("VNC: соединение закрыто") }
            done += n
        }
        return data
    }
    private func u16() throws -> Int { let d = try read(2); return Int(d[0]) << 8 | Int(d[1]) }
    private func u32() throws -> UInt32 { try read(4).reduce(0) { $0 << 8 | UInt32($1) } }

    private func send(_ data: Data) {
        writeQueue.async { [self] in
            guard open else { return }
            var done = 0
            while done < data.count {
                let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + done, data.count - done) }
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return }
                done += n
            }
        }
    }
}

private func be16(_ v: Int) -> Data { let c = UInt16(clamping: v); return Data([UInt8(c >> 8), UInt8(c & 255)]) }
private func be32(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }

enum UnixSocket {
    static func connect(_ path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw OknoError("Не удалось создать сокет") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd); throw OknoError("Слишком длинный путь к сокету")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { close(fd); throw OknoError("Нет связи с виртуальной машиной") }
        return fd
    }
}
