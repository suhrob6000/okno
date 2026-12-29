import AppKit
import OknoCore

/// Окно Mac, в котором живёт одно окно Windows.
final class GuestPanel: NSWindow {
    var focusable = true
    override var canBecomeKey: Bool { focusable }
    override var canBecomeMain: Bool { focusable }
    /// Место окна выбирает Windows, macOS его не сдвигает.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Coherence: каждому окну Windows — своё окно Mac с тенью, местом в Mission Control и сворачиванием в Dock.
@MainActor
final class GuestWindows: NSObject, NSWindowDelegate {
    @MainActor private final class Item {
        let panel: GuestPanel, view: DisplayView
        var info: GuestWindow
        var frame = NSRect.zero
        let still = Still()
        /// Когда просили Windows нарисовать закрытое окно и через сколько просить снова.
        var asked: TimeInterval?, pause: TimeInterval = 10
        func isStale(at now: TimeInterval) -> Bool {
            !info.popup && !info.minimized && !view.covers.isEmpty && still.image != nil && now - (asked ?? 0) >= pause
        }
        init(_ panel: GuestPanel, _ view: DisplayView, _ info: GuestWindow) { self.panel = panel; self.view = view; self.info = info }
    }
    private(set) var area: CoherenceArea
    private let k: () -> CGFloat
    private let make: () -> DisplayView?
    private let tell: ([String: Any]) -> Void
    private var items: [Int: Item] = [:]
    private var order: [Int] = [], front = 0
    /// Окно закрылось под нажатой кнопкой: убираем, когда её отпустят, иначе Windows не узнает об отпускании.
    private var leaving: [Item] = []
    private var syncing = false
    private var timer: Timer?, frames = 0
    /// Пришёл новый кадр.
    func newFrame() { frames += 1; views.forEach { $0.setNeedsRender() }; meter("frame") }
    /// Только для проверок: расходятся ли край окна в кадре и край, по которому Okno его вырезает.
    private static let metered = ProcessInfo.processInfo.environment["OKNO_EDGES"] != nil
    private func meter(_ why: String) {
        guard Self.metered, let item = items.values.first(where: { $0.info.title == "OKNO-EDGE" }) else { return }
        let r = item.view.crop?.rect ?? item.info.rect, now = ProcessInfo.processInfo.systemUptime
        item.view.framebuffer.edge(x: Int(r.minX) + 40, y: Int(r.minY) + 60) { debugLog("edge \(why) \(now) \(Int(r.maxX)) \($0)") }
    }

    init(area: CoherenceArea, k: @escaping () -> CGFloat, make: @escaping () -> DisplayView?, tell: @escaping ([String: Any]) -> Void) {
        (self.area, self.k, self.make, self.tell) = (area, k, make, tell)
        super.init()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.keepStills() } }
    }

    /// Подключили или отключили монитор, сдвинулся Dock.
    func move(to new: CoherenceArea) {
        area = new
        for item in items.values { item.frame = .zero; apply(item.info, to: item) }
    }

    private func keepStills() {
        let now = ProcessInfo.processInfo.systemUptime
        for (id, item) in items where !item.info.popup && !item.info.minimized {
            let view = item.view
            if item.still.keep(item.info.rect, covers: view.covers, from: view.framebuffer, at: now, frame: frames) {
                view.still = item.still.image
                if !view.covers.isEmpty { view.setNeedsRender() }
            }
            // Окно открылось уже закрытым: просим Windows нарисовать его один раз.
            if item.still.image == nil, !view.covers.isEmpty, item.asked == nil { item.asked = now; tell(["t": "shot", "id": id]) }
        }
        // Под другими окнами программа продолжает работать: изредка обновляем картинку, по одному окну за раз.
        let stale = items.filter { $0.value.isStale(at: now) }.min { ($0.value.asked ?? 0) < ($1.value.asked ?? 0) }
        if let stale { stale.value.asked = now; tell(["t": "shot", "id": stale.key, "again": true]) }
    }
    /// Только для проверок: каждое окно в свой файл.
    func debugViews(in folder: URL) {
        for (id, item) in items {
            debugLog("view \(id) \(item.info.title) covers \(item.view.covers.count) still \(item.still.image != nil) minimized \(item.info.minimized)")
            if let image = item.view.snapshot() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("view-\(id).png")) }
        }
    }
    /// took — сколько секунд Windows рисовала окно: медленные просим реже, чтобы не занимать процессор больше чем на пару процентов.
    func shot(_ id: Int, _ picture: CGImage, took: TimeInterval) {
        guard let item = items[id] else { return }
        item.pause = max(10, took * 40)
        guard let source = item.view.framebuffer.texture else { return }
        item.still.take(picture, for: item.info.rect, like: source, device: item.view.framebuffer.device)
        item.view.still = item.still.image
        item.view.setNeedsRender()
    }

    var isKey: Bool { items.values.contains { $0.panel.isKeyWindow } }
    var views: [DisplayView] { items.values.map(\.view) + leaving.map(\.view) }

    func update(_ desktop: GuestDesktop) {
        syncing = true
        defer { syncing = false }
        let ids = Set(desktop.windows.map(\.id))
        for id in items.keys where !ids.contains(id) { remove(id) }
        let covers = desktop.covers, moment = ProcessInfo.processInfo.systemUptime
        // Снизу вверх: новое окно встаёт над теми, что под ним.
        for info in desktop.windows.reversed() {
            let over = covers[info.id] ?? []
            if let item = items[info.id], !info.minimized, item.view.covers != over || item.info.rect != info.rect {
                item.still.disturb(at: moment)
                item.view.covers = over
                item.view.setNeedsRender()
            }
            place(info, front: desktop.front == info.id)
            if info.minimized == false { items[info.id]?.view.covers = over }
        }
        // Порядок и активное окно трогаем, только если их сменила Windows: иначе запоздавшее
        // сообщение отменило бы щелчок, который человек только что сделал на Mac.
        let now = desktop.windows.filter { !$0.minimized }.map(\.id)
        if now != order { order = now; arrange() }
        meter("list")
        if desktop.front != front {
            front = desktop.front
            if NSApp.isActive, let item = items[front], !item.info.minimized, !item.panel.isKeyWindow { item.panel.makeKey() }
        }
    }

    private func place(_ info: GuestWindow, front: Bool) {
        let item: Item
        if let old = items[info.id] { item = old } else {
            guard !info.minimized || !info.title.isEmpty, let view = make() else { return }
            let panel = GuestPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: info.popup ? .borderless : [.borderless, .miniaturizable, .closable],
                                   backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isMovable = false
            panel.hasShadow = true
            panel.animationBehavior = .none
            panel.tabbingMode = .disallowed
            panel.acceptsMouseMovedEvents = true
            panel.ignoresMouseEvents = false   // и прозрачные края: за них окно растягивают
            panel.collectionBehavior = info.popup ? [.transient, .ignoresCycle, .fullScreenAuxiliary] : [.managed, .participatesInCycle, .fullScreenAuxiliary]
            panel.isExcludedFromWindowsMenu = info.popup
            panel.delegate = self
            panel.contentView = view
            panel.makeFirstResponder(view)
            item = Item(panel, view, info)
            items[info.id] = item
            view.released = { [weak self] in self?.sweep() }
            if info.minimized {
                // Содержимого свёрнутого окна у нас ещё нет.
                panel.miniwindowImage = NSApp.applicationIconImage
                apply(info, to: item)
                panel.miniaturize(nil)
                return
            }
        }
        let old = item.info, new = item.frame == .zero
        item.info = info
        // Меню клавиатуру не забирает, а «Пуск» и окна входа без рамки — да.
        item.panel.focusable = !info.popup || front
        if item.panel.title != info.title { item.panel.title = info.title }
        if info.minimized {
            if !old.minimized, !item.panel.isMiniaturized {
                // На экране Windows окна уже нет: в Dock уходит его последний вид.
                item.view.covers = [old.rect]
                item.view.render(now: true)
                item.panel.miniaturize(nil)
            }
            return
        }
        if new || old.rect != info.rect || old.outer != info.outer || old.maximized != info.maximized { apply(info, to: item) }
        if item.panel.isMiniaturized { item.panel.miniwindowImage = nil; item.panel.deminiaturize(nil) }
        else if !item.panel.isVisible { item.panel.orderFront(nil); item.view.render(now: true); item.panel.invalidateShadow() }
    }

    private func apply(_ info: GuestWindow, to item: Item) {
        guard !info.minimized || item.frame == .zero else { return }
        let frame = info.minimized ? NSRect(x: area.main.frame.midX, y: area.main.frame.midY, width: 400, height: 300) : GuestDesktop.place(info.outer, on: area.frame, k: k())
        let resized = frame.size != item.frame.size
        item.frame = frame
        item.view.crop = .init(outer: info.outer, rect: info.rect, rounded: !info.maximized)
        // Окно и его картинка сдвигаются вместе.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        item.view.held = true
        item.panel.setFrame(frame, display: false)
        item.view.held = false
        item.view.render(now: true)
        CATransaction.commit()
        if resized { item.panel.invalidateShadow() }
    }

    /// Ставит окна в тот же порядок, что в Windows, не трогая окна других программ, если порядок уже верный.
    private func arrange() {
        let wanted = order.compactMap { items[$0]?.panel }.filter { $0.isVisible && !$0.isMiniaturized }
        let numbers = Dictionary(uniqueKeysWithValues: wanted.map { ($0.windowNumber, $0) })
        let now = (NSWindow.windowNumbers(options: []) ?? []).compactMap { numbers[$0.intValue] }
        guard wanted.count > 1 || now.first !== wanted.first, now != wanted else { return }
        if NSApp.isActive { wanted.first?.orderFront(nil) }
        for (above, below) in zip(wanted, wanted.dropFirst()) { below.order(.below, relativeTo: above.windowNumber) }
    }

    private func remove(_ id: Int) {
        guard let item = items.removeValue(forKey: id) else { return }
        if item.view.isDragging { item.panel.alphaValue = 0; leaving.append(item) } else { close(item) }
    }
    private func sweep() { let old = leaving; leaving = []; old.forEach(close) }
    private func close(_ item: Item) {
        item.view.releaseKeys()
        item.view.stop()
        item.panel.delegate = nil
        item.panel.orderOut(nil)
        item.panel.close()
    }
    func closeAll() {
        timer?.invalidate()
        items.values.forEach(close)
        items = [:]
        sweep()
    }

    func show() {
        let top = order.first { items[$0].map { !$0.info.popup } ?? false }
        if let item = items[front] ?? top.flatMap({ items[$0] }) { item.panel.makeKeyAndOrderFront(nil) }
    }
    /// Показывает верхнее окно из названных.
    func raise(_ ids: Set<Int>) {
        guard let id = order.first(where: ids.contains) ?? items.keys.first(where: ids.contains), let item = items[id] else { return }
        tell(["t": "activate", "id": id])
        if item.info.minimized { item.panel.deminiaturize(nil) }
        syncing = true
        item.panel.makeKeyAndOrderFront(nil)
        syncing = false
    }
    func contains(_ p: NSPoint) -> Bool {
        items.values.contains { !$0.info.minimized && GuestDesktop.place($0.info.rect, on: area.frame, k: k()).contains(p) }
    }

    private func id(_ n: Notification) -> Int? { items.first { $0.value.panel === n.object as? NSWindow }?.key }
    func windowDidBecomeKey(_ n: Notification) {
        guard !syncing, let id = id(n), id != front else { return }
        // Щелчок Windows получит и сама, а выбор окна клавишами, в Dock или Mission Control — нет.
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(NSApp.currentEvent?.type) { return }
        tell(["t": "activate", "id": id])
    }
    func windowDidResignKey(_ n: Notification) { id(n).flatMap { items[$0] }?.view.releaseKeys() }
    func windowDidDeminiaturize(_ n: Notification) {
        guard !syncing, let id = id(n), items[id]?.info.minimized == true else { return }
        tell(["t": "activate", "id": id])
    }
    func windowDidMiniaturize(_ n: Notification) {
        guard let id = id(n), items[id]?.info.minimized == false else { return }
        tell(["t": "minimize", "id": id])
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let id = items.first(where: { $0.value.panel === sender })?.key { tell(["t": "close", "id": id]) }
        return false
    }
}
