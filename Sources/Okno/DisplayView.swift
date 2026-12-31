import AppKit
import IOSurface
import Metal
import MetalPerformanceShaders
import QuartzCore
import OknoCore

/// Только для проверок (OKNO_PACE — файл): сколько кадров показано и сколько прошло от кадра Windows до экрана.
final class FramePace: @unchecked Sendable {
    static let shared = ProcessInfo.processInfo.environment["OKNO_PACE"].map(FramePace.init)
    private let lock = NSLock(), path: String
    private var arrived: CFTimeInterval?, came = 0, area = 0.0, waits: [Double] = [], copies: [Double] = [], since = CACurrentMediaTime()
    private init(_ path: String) { self.path = path }
    func frame(_ part: Double) { lock.withLock { came += 1; area += part; if arrived == nil { arrived = CACurrentMediaTime() } } }
    func copied(_ seconds: Double) { lock.withLock { copies.append(seconds) } }
    func rendering(_ drawable: CAMetalDrawable) {
        guard let start = lock.withLock({ () -> CFTimeInterval? in defer { arrived = nil }; return arrived }) else { return }
        drawable.addPresentedHandler { [self] d in if d.presentedTime > 0 { shown(d.presentedTime - start) } }
    }
    private func shown(_ wait: Double) {
        let line: String? = lock.withLock {
            waits.append(wait)
            let now = CACurrentMediaTime(), time = now - since
            guard time >= 2 else { return nil }
            defer { came = 0; area = 0; waits = []; copies = []; since = now }
            let w = waits.sorted(), c = copies.reduce(0, +) / Double(max(1, copies.count))
            return String(format: "%.0f came %.1f shown %.1f fps, wait median %.1f p95 %.1f ms, part %.2f, copy %.2f ms\n", Date().timeIntervalSince1970,
                          Double(came) / time, Double(w.count) / time, w[w.count / 2] * 1000, w[w.count * 95 / 100] * 1000, area / Double(max(1, came)), c * 1000)
        }
        guard let line else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close()
    }
}

/// Кадровый буфер гостя в текстуре Metal. Пишет поток экрана, читает главный поток.
final class Framebuffer: @unchecked Sendable {
    let device: MTLDevice
    /// Одна очередь на копирование и показ: команды в ней выполняются по порядку, поэтому кадр не рвётся.
    let queue: MTLCommandQueue
    private let lock = NSLock()
    private var current: MTLTexture?
    private var source: MTLTexture?   // поверхность движка с 3D
    private var whole = true

    init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
    }

    func attach(_ surface: IOSurfaceRef, _ width: Int, _ height: Int) {
        let format: MTLPixelFormat = IOSurfaceGetPixelFormat(surface) == 0x5247_4241 ? .rgba8Unorm : .bgra8Unorm
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.storageMode = .shared
        let new = device.makeTexture(descriptor: d, iosurface: surface, plane: 0)
        lock.withLock {
            source = new
            whole = true
            if current?.width != width || current?.height != height || current?.pixelFormat != format { current = device.makeTexture(descriptor: d) }
        }
    }

    /// Копирует изменившуюся часть на видеокарте; done — поверхность свободна, shown — кадр готов.
    func blit(_ x: Int, _ y: Int, _ w: Int, _ h: Int, done: @escaping @Sendable () -> Void, shown: @escaping @Sendable () -> Void) {
        let (from, to, all) = lock.withLock { () -> (MTLTexture?, MTLTexture?, Bool) in let a = whole; whole = false; return (source, current, a) }
        guard let from, let to, let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeBlitCommandEncoder() else { done(); return }
        let left = all ? 0 : min(max(0, x), from.width), top = all ? 0 : min(max(0, y), from.height)
        let size = MTLSize(width: all ? from.width : min(w, from.width - left), height: all ? from.height : min(h, from.height - top), depth: 1)
        if size.width > 0, size.height > 0 {
            encoder.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: left, y: top, z: 0), sourceSize: size,
                         to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: left, y: top, z: 0))
        }
        encoder.endEncoding()
        FramePace.shared?.frame(Double(size.width * size.height) / Double(max(1, from.width * from.height)))
        buffer.addCompletedHandler { b in done(); FramePace.shared?.copied(b.gpuEndTime - b.gpuStartTime) }
        buffer.commit()
        shown()
    }

    var texture: MTLTexture? { lock.withLock { current } }

    func resize(_ width: Int, _ height: Int) {
        guard width > 0, height > 0 else { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.storageMode = .shared
        let new = device.makeTexture(descriptor: d)
        lock.withLock { current = new }
    }

    func write(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ p: UnsafeRawPointer) {
        texture?.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: p, bytesPerRow: w * 4)
    }

    func copy(_ fromX: Int, _ fromY: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        guard let texture else { return }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(fromX, fromY, w, h), mipmapLevel: 0)
        write(x, y, w, h, bytes)
    }

    /// Только для проверок: где в строке кадра кончается сплошной цвет, начатый в точке x.
    func edge(x: Int, y: Int, found: @escaping @Sendable (Int) -> Void) {
        guard let texture, x >= 0, y >= 0, x < texture.width, y < texture.height, let buffer = queue.makeCommandBuffer(),
              let bytes = device.makeBuffer(length: texture.width * 4, options: .storageModeShared), let encoder = buffer.makeBlitCommandEncoder() else { return }
        let w = texture.width
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: y, z: 0), sourceSize: MTLSize(width: w, height: 1, depth: 1),
                     to: bytes, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * 4)
        encoder.endEncoding()
        nonisolated(unsafe) let row = bytes
        buffer.addCompletedHandler { _ in
            let p = row.contents().bindMemory(to: UInt32.self, capacity: w)
            var end = x
            while end < w, p[end] & 0xffffff == p[x] & 0xffffff { end += 1 }
            found(end)
        }
        buffer.commit()
    }

    /// Кадр читается через видеокарту: у текстуры, в которую она пишет, процессор видит мусор.
    func snapshot(maxWidth: Int = .max) -> CGImage? {
        guard let texture, let buffer = queue.makeCommandBuffer() else { return nil }
        var from = texture
        if texture.width > maxWidth {
            let h = max(1, texture.height * maxWidth / texture.width)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: texture.pixelFormat, width: maxWidth, height: h, mipmapped: false)
            d.storageMode = .private
            d.usage = [.shaderRead, .shaderWrite]
            guard let small = device.makeTexture(descriptor: d) else { return nil }
            MPSImageBilinearScale(device: device).encode(commandBuffer: buffer, sourceTexture: texture, destinationTexture: small)
            from = small
        }
        let w = from.width, h = from.height
        guard let bytes = device.makeBuffer(length: w * h * 4, options: .storageModeShared), let encoder = buffer.makeBlitCommandEncoder() else { return nil }
        encoder.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                     to: bytes, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        var data = Data(bytes: bytes.contents(), count: w * h * 4)
        if from.pixelFormat == .rgba8Unorm {
            data.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
                for i in stride(from: 0, to: p.count, by: 4) { p.swapAt(i, i + 2) }
            }
        }
        return Self.image(data, w, h, alpha: .noneSkipFirst)
    }

    static func image(_ data: Data, _ w: Int, _ h: Int, alpha: CGImageAlphaInfo) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

final class DisplayView: NSView {
    let framebuffer: Framebuffer
    var client: GuestDisplay?
    var commandIsControl = true
    var dropFiles: ([URL]) -> Void = { _ in }
    /// Одно окно Windows в пикселях её экрана: outer — что занимает вид, rect — видимая часть; nil — весь экран.
    struct Crop: Equatable { var outer: CGRect, rect: CGRect, rounded: Bool }
    var crop: Crop?
    /// Как выглядело окно, пока его не закрыли, и чем оно закрыто сейчас.
    var still: MTLTexture?, covers: [CGRect] = []
    /// Точка Windows под точкой экрана Mac. В Coherence окно едет под указателем, поэтому считаем от экрана, а не от окна.
    var locate: ((NSPoint) -> CGPoint?)?
    /// Попадает ли точка экрана Mac в какое-нибудь окно Windows.
    var hits: ((NSPoint) -> Bool)?
    /// Все кнопки мыши отпущены.
    var released: () -> Void = {}
    private var hovered = false
    var scale: CGFloat = 1
    /// Человек работает мышью или клавиатурой в Windows.
    var used: () -> Void = {}

    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var buttons: UInt8 = 0
    private var pressed: [UInt16: UInt32] = [:]
    private static var capsLock = false
    private var scrollRest = CGPoint.zero
    private(set) var cursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)
    var isDragging: Bool { buttons != 0 }
    /// Указатель с зажатой кнопкой ушёл за пределы Windows: возможно, тащат файл.
    var draggedOut: () -> Void = {}
    private var offeredDrag = false
    private var lastDrag: NSEvent?

    private static var ready: MTLRenderPipelineState?   // меню открываются часто, шейдер собираем один раз
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 position [[position]]; float2 uv; };
    struct U { float2 origin; float2 size; float2 guest; float2 from; float2 area; float4 rect; float radius; int masked; int covers; };
    vertex V vert(uint i [[vertex_id]], constant U &u [[buffer(0)]]) {
        float2 p = float2(i & 1, i >> 1);
        V o; o.uv = (u.from + p * u.area) / u.guest; o.position = float4(u.origin + p * u.size, 0, 1); return o;
    }
    fragment float4 frag(V in [[stage_in]], constant U &u [[buffer(0)]], constant float4 *cover [[buffer(1)]], texture2d<float> t [[texture(0)]], texture2d<float> still [[texture(1)]]) {
        constexpr sampler s(filter::linear);
        float a = 1;
        if (u.masked) {
            float2 p = in.uv * u.guest, half_ = u.rect.zw * .5;
            float r = min(u.radius, min(half_.x, half_.y));
            float2 q = abs(p - u.rect.xy - half_) - half_ + r;
            a = clamp(.5 - (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r), 0.0, 1.0);
            if (any(p < 0) || any(p > u.guest)) a = 0;   // часть окна за краем экрана Windows
            // Закрытую другим окном часть берём из памяти.
            for (int i = 0; i < u.covers; i++)
                if (all(p >= cover[i].xy) && all(p < cover[i].xy + cover[i].zw)) return float4(still.sample(s, (p - u.rect.xy) / u.rect.zw).rgb * a, a);
        }
        return float4(t.sample(s, in.uv).rgb * a, a);
    }
    """
    private struct Uniforms {
        var origin: SIMD2<Float>, size: SIMD2<Float>, guest: SIMD2<Float>, from: SIMD2<Float>, area: SIMD2<Float>
        var rect: SIMD4<Float>, radius: Float, masked: Int32, covers: Int32 = 0
    }

    init(framebuffer: Framebuffer, single: Bool = false) throws {
        self.framebuffer = framebuffer
        queued = single ? 3 : 2
        let device = framebuffer.device
        queue = framebuffer.queue
        if let ready = Self.ready, ready.device === device { pipeline = ready } else {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "vert")
            d.fragmentFunction = library.makeFunction(name: "frag")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: d)
            Self.ready = pipeline
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 1024, height: 768))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, single ? .activeAlways : .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Весь экран: третий кадр только стоял бы в очереди, при движении это лишние 5–10 мс.
    /// Отдельное окно Windows: кадр, показанный вместе с новым размером, занят до конца этой перемены.
    /// Двух тогда не хватает, и Okno замирает на секунду в ожидании свободного.
    private let queued: Int

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = framebuffer.device
        l.pixelFormat = .bgra8Unorm
        l.framebufferOnly = true
        l.allowsNextDrawableTimeout = true
        l.maximumDrawableCount = queued
        return l
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Рисование

    private var guestSize: CGSize? { framebuffer.texture.map { CGSize(width: $0.width, height: $0.height) } }

    /// Область экрана гостя внутри вида с сохранением пропорций.
    var contentRect: CGRect {
        if crop != nil { return bounds }
        guard let g = guestSize, bounds.width > 0, bounds.height > 0 else { return bounds }
        let k = min(bounds.width / g.width, bounds.height / g.height)
        let size = CGSize(width: g.width * k, height: g.height * k)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); if !held { render() } }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); render() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); render() }

    /// Рисуем не чаще обновления монитора: ожидание экрана не должно задерживать мышь.
    private var link: CADisplayLink?
    private var pacer = FramePacer()
    func setNeedsRender() {
        if link == nil {
            link = displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
        if pacer.frame() { render() }
    }
    @objc private func tick() {
        switch pacer.tick() {
        case .draw: render()
        case .wait: break
        case .sleep: link?.isPaused = true
        }
    }
    func stop() { link?.invalidate(); link = nil }

    /// now — показать вместе с переменой размера и места окна.
    /// Размер меняет Coherence и сразу после этого рисует сама: второй раз на то же изменение не рисуем.
    var held = false
    func render(now: Bool = false) {
        guard let window, window.isVisible, !window.isMiniaturized, let layer = layer as? CAMetalLayer, let texture = framebuffer.texture,
              bounds.width > 0, bounds.height > 0 else { return }
        let factor = window.backingScaleFactor
        layer.contentsScale = factor
        layer.isOpaque = crop == nil
        let size = CGSize(width: (bounds.width * factor).rounded(), height: (bounds.height * factor).rounded())
        if layer.drawableSize != size { layer.drawableSize = size }
        layer.presentsWithTransaction = now
        let asked = CACurrentMediaTime()
        defer { if CACurrentMediaTime() - asked > 0.1 { debugLog("render stalled \(Int((CACurrentMediaTime() - asked) * 1000)) ms") } }
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: crop == nil ? 1 : 0)
        guard encode(texture, pass, buffer) else { return }
        FramePace.shared?.rendering(drawable)
        if now {
            buffer.commit()
            buffer.waitUntilScheduled()
            drawable.present()
            pacer.drawn()
        } else {
            buffer.present(drawable)
            buffer.commit()
        }
    }

    private func encode(_ texture: MTLTexture, _ pass: MTLRenderPassDescriptor, _ buffer: MTLCommandBuffer) -> Bool {
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let r = contentRect, whole = CGRect(x: 0, y: 0, width: texture.width, height: texture.height)
        let outer = crop?.outer ?? whole, rect = crop?.rect ?? whole
        func pair(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> { [Float(x), Float(y)] }
        var u = Uniforms(origin: pair(r.minX / bounds.width * 2 - 1, 1 - r.minY / bounds.height * 2),
                         size: pair(r.width / bounds.width * 2, -r.height / bounds.height * 2),
                         guest: pair(whole.width, whole.height), from: pair(outer.minX, outer.minY), area: pair(outer.width, outer.height),
                         rect: [Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)],
                         radius: crop?.rounded == true ? Float(8 * scale) : 0, masked: crop == nil ? 0 : 1)
        var hidden: [SIMD4<Float>] = still == nil ? [] : covers.prefix(32).map { [Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)] }
        u.covers = Int32(hidden.count)
        if hidden.isEmpty { hidden = [.zero] }
        encoder.setFragmentBytes(hidden, length: hidden.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(still ?? texture, index: 1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        return true
    }

    /// Только для проверок: то, что вид показывает сейчас.
    func snapshot() -> CGImage? {
        guard let source = framebuffer.texture, bounds.width >= 1, let buffer = queue.makeCommandBuffer() else { return nil }
        let w = Int(bounds.width), h = Int(bounds.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        guard let target = source.device.makeTexture(descriptor: d) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard encode(source, pass, buffer) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { target.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        return Framebuffer.image(data, w, h, alpha: .premultipliedFirst)
    }

    // MARK: Мышь

    private func guestPoint(_ p: CGPoint) -> CGPoint? {
        guard let g = guestSize else { return nil }
        let r = contentRect
        guard r.width > 0, r.height > 0 else { return nil }
        return CGPoint(x: min(max(0, (p.x - r.minX) / r.width * g.width), g.width - 1),
                       y: min(max(0, (p.y - r.minY) / r.height * g.height), g.height - 1))
    }

    private func sendPointer(_ event: NSEvent, extra: UInt8 = 0) {
        used()
        let at = locate == nil ? guestPoint(convert(event.locationInWindow, from: nil)) : locate?(Self.onScreen(event))
        guard let p = at else { return }
        client?.pointer(x: Int(p.x), y: Int(p.y), buttons: buttons | extra)
    }
    /// Место события на экране: окно могло сдвинуться, пока событие ждало очереди.
    private static func onScreen(_ e: NSEvent) -> NSPoint {
        if let p = e.cgEvent?.location, let main = NSScreen.screens.first { return NSPoint(x: p.x, y: main.frame.maxY - p.y) }
        return e.window?.convertPoint(toScreen: e.locationInWindow) ?? NSEvent.mouseLocation
    }
    private func button(_ event: NSEvent, _ bit: UInt8, down: Bool) {
        if down { window?.makeFirstResponder(self); buttons |= bit } else { buttons &= ~bit }
        sendPointer(event)
        if !down, buttons == 0 { released() }
    }
    override func mouseDown(with e: NSEvent) { button(e, 1, down: true) }
    override func mouseUp(with e: NSEvent) { button(e, 1, down: false) }
    override func rightMouseDown(with e: NSEvent) { button(e, 4, down: true) }
    override func rightMouseUp(with e: NSEvent) { button(e, 4, down: false) }
    override func otherMouseDown(with e: NSEvent) { button(e, 2, down: true) }
    override func otherMouseUp(with e: NSEvent) { button(e, 2, down: false) }
    override func mouseMoved(with e: NSEvent) { cursor.set(); sendPointer(e) }
    override func mouseDragged(with e: NSEvent) {
        lastDrag = e
        sendPointer(e)
        let outside = hits.map { !$0(Self.onScreen(e)) } ?? !bounds.contains(convert(e.locationInWindow, from: nil))
        if !outside { offeredDrag = false } else if !offeredDrag, buttons == 1 { offeredDrag = true; draggedOut() }
    }
    /// Продолжает перетаскивание, начатое в Windows, средствами macOS.
    func continueDrag(_ files: [DragExport.Item], source: DragExport) {
        guard buttons & 1 != 0, let event = lastDrag, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        buttons = 0
        sendPointer(event)
        beginDraggingSession(with: source.items(files, at: convert(event.locationInWindow, from: nil)), event: event, source: source)
    }
    override func rightMouseDragged(with e: NSEvent) { sendPointer(e) }
    override func otherMouseDragged(with e: NSEvent) { sendPointer(e) }
    override func mouseEntered(with e: NSEvent) { hovered = true; cursor.set() }
    override func mouseExited(with e: NSEvent) { hovered = false; NSCursor.arrow.set() }

    override func scrollWheel(with e: NSEvent) {
        let step: CGFloat = e.hasPreciseScrollingDeltas ? 24 : 1
        scrollRest.x += e.scrollingDeltaX; scrollRest.y += e.scrollingDeltaY
        func drain(_ rest: inout CGFloat, _ positive: UInt8, _ negative: UInt8) {
            var limit = 8
            while abs(rest) >= step, limit > 0 {
                let bit = rest > 0 ? positive : negative
                sendPointer(e, extra: bit); sendPointer(e)
                rest -= rest > 0 ? step : -step
                limit -= 1
            }
        }
        drain(&scrollRest.y, 8, 16)
        drain(&scrollRest.x, 32, 64)
        if e.phase == .ended || e.phase == .cancelled { scrollRest = .zero }
    }

    /// Щипок: в Windows масштаб меняет Ctrl с колесом.
    private var pinched: CGFloat = 0
    var pinchZooms = true
    override func magnify(with e: NSEvent) {
        guard pinchZooms else { return }
        if e.phase == .began { pinched = 0 }
        pinch(e.magnification, e)
    }
    /// Мышь и клавиатура для Windows — разные устройства. Поэтому Ctrl нажимаем чуть раньше колеса, а отпускаем, когда щипок затих.
    private var zoomReady: Date?, zoomEnd: DispatchWorkItem?
    func pinch(_ change: CGFloat, _ e: NSEvent) {
        pinched += change
        guard abs(pinched) >= Self.pinchStep else { return }
        if zoomReady == nil, !pressed.values.contains(KeyMap.leftControl) {
            press(KeyMap.leftControl, down: true)
            zoomReady = Date(timeIntervalSinceNow: 0.05)
        }
        zoomEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.endZoom() }
        zoomEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: end)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, zoomReady?.timeIntervalSinceNow ?? 0)) { [weak self] in self?.zoom(e) }
    }
    private static let pinchStep: CGFloat = 0.08
    private func zoom(_ e: NSEvent) {
        var limit = 4
        while abs(pinched) >= Self.pinchStep, limit > 0 {
            sendPointer(e, extra: pinched > 0 ? 8 : 16); sendPointer(e)
            pinched -= pinched > 0 ? Self.pinchStep : -Self.pinchStep
            limit -= 1
        }
    }
    private func endZoom() {
        zoomEnd?.cancel()
        zoomEnd = nil
        if zoomReady != nil { press(KeyMap.leftControl, down: false) }
        zoomReady = nil
    }

    func setCursor(_ c: RFBClient.Cursor) {
        let image: NSImage
        if c.width * c.height > 0, let cg = Framebuffer.image(c.bgra, c.width, c.height, alpha: c.premultiplied ? .premultipliedFirst : .first) {
            image = NSImage(cgImage: cg, size: NSSize(width: CGFloat(c.width) / scale, height: CGFloat(c.height) / scale))
        } else { image = NSImage(size: NSSize(width: 1, height: 1)) }
        setCursor(NSCursor(image: image, hotSpot: NSPoint(x: CGFloat(c.hotX) / scale, y: CGFloat(c.hotY) / scale)))
    }
    func setCursor(_ new: NSCursor) {
        cursor = new
        guard let window else { return }
        if crop == nil ? window.isKeyWindow && bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) : hovered { cursor.set() }
    }

    // MARK: Клавиатура

    private func code(_ key: UInt16) -> UInt32? {
        key == 55 ? (commandIsControl ? KeyMap.leftControl : KeyMap.windows) : KeyMap.table[key]
    }
    override func keyDown(with e: NSEvent) {
        used()
        endZoom()
        guard let code = code(e.keyCode) else { return }
        pressed[e.keyCode] = code
        press(code, down: true)
    }
    override func keyUp(with e: NSEvent) {
        guard let code = pressed.removeValue(forKey: e.keyCode) else { return }
        press(code, down: false)
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.type == .keyDown, e.modifierFlags.contains(.command) else { return false }
        // ⌃⌘ оставляем командам Okno.
        if e.modifierFlags.contains(.control) { return false }
        used()
        guard let code = code(e.keyCode) else { return false }
        // macOS не присылает keyUp при зажатой ⌘, поэтому отпускаем сразу.
        press(code, down: true)
        press(code, down: false)
        return true
    }
    override func flagsChanged(with e: NSEvent) {
        guard let code = code(e.keyCode) else { return }
        if e.keyCode == 57 {
            // Клавиша может переключать язык ввода Mac: тогда Caps Lock не включается, и Windows о ней знать не нужно.
            let on = e.modifierFlags.contains(.capsLock)
            if on != Self.capsLock { Self.capsLock = on; press(code, down: true); press(code, down: false) }
            return
        }
        if let old = pressed.removeValue(forKey: e.keyCode) { press(old, down: false); return }
        // Отпускание могло случиться, пока окно было неактивно: нажатие засчитываем только с флагом.
        let flag: NSEvent.ModifierFlags = switch e.keyCode {
        case 54, 55: .command
        case 56, 60: .shift
        case 58, 61: .option
        default: .control
        }
        guard e.modifierFlags.contains(flag) else { return }
        pressed[e.keyCode] = code
        press(code, down: true)
    }
    private func press(_ code: UInt32, down: Bool) {
        guard let client else { return }
        KeyGate.shared.pass { client.key(code, down: down) }
    }
    func releaseKeys() {
        endZoom()
        pressed.values.forEach { press($0, down: false) }
        pressed.removeAll()
        buttons = 0
    }

    // MARK: Перетаскивание файлов

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        dropFiles(urls)
        return !urls.isEmpty
    }
}

/// Придерживает нажатия, пока Windows меняет раскладку: иначе первая буква попала бы в прежний язык.
@MainActor
final class KeyGate {
    static let shared = KeyGate()
    private var waiting: [() -> Void] = [], closed = false, turn = 0

    func pass(_ key: @escaping () -> Void) { if closed { waiting.append(key) } else { key() } }
    /// Дольше четверти секунды не ждём: программа могла не принять смену языка.
    func close() {
        closed = true
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if self?.turn == mine { self?.open() } }
    }
    func open() {
        closed = false
        let keys = waiting
        waiting = []
        keys.forEach { $0() }
    }
}
