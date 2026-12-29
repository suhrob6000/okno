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
    private final class Item {
        let panel: GuestPanel, view: DisplayView
        var info: GuestWindow
        var frame = NSRect.zero
        init(_ panel: GuestPanel, _ view: DisplayView, _ info: GuestWindow) { self.panel = panel; self.view = view; self.info = info }
    }
    let screen: NSScreen
    private let k: () -> CGFloat
    private let make: () -> DisplayView?
    private let tell: ([String: Any]) -> Void
    private var items: [Int: Item] = [:]
    private var order: [Int] = [], front = 0
    /// Окно закрылось под нажатой кнопкой: убираем, когда её отпустят, иначе Windows не узнает об отпускании.
    private var leaving: [Item] = []
    private var syncing = false

    init(screen: NSScreen, k: @escaping () -> CGFloat, make: @escaping () -> DisplayView?, tell: @escaping ([String: Any]) -> Void) {
        (self.screen, self.k, self.make, self.tell) = (screen, k, make, tell)
    }

    var isKey: Bool { items.values.contains { $0.panel.isKeyWindow } }
    var views: [DisplayView] { items.values.map(\.view) + leaving.map(\.view) }

    func update(_ desktop: GuestDesktop) {
        syncing = true
        defer { syncing = false }
        let ids = Set(desktop.windows.map(\.id))
        for id in items.keys where !ids.contains(id) { remove(id) }
        // Снизу вверх: новое окно встаёт над теми, что под ним.
        for info in desktop.windows.reversed() { place(info, front: desktop.front == info.id) }
        // Порядок и активное окно трогаем, только если их сменила Windows: иначе запоздавшее
        // сообщение отменило бы щелчок, который человек только что сделал на Mac.
        let now = desktop.windows.filter { !$0.minimized }.map(\.id)
        if now != order { order = now; arrange() }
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
            if !old.minimized, !item.panel.isMiniaturized { item.panel.miniaturize(nil) }
            return
        }
        if new || old.rect != info.rect || old.outer != info.outer || old.maximized != info.maximized { apply(info, to: item) }
        if item.panel.isMiniaturized { item.panel.miniwindowImage = nil; item.panel.deminiaturize(nil) }
        else if !item.panel.isVisible { item.panel.orderFront(nil); item.view.render(now: true); item.panel.invalidateShadow() }
    }

    private func apply(_ info: GuestWindow, to item: Item) {
        guard !info.minimized || item.frame == .zero else { return }
        let frame = info.minimized ? NSRect(x: screen.frame.midX, y: screen.frame.midY, width: 400, height: 300) : GuestDesktop.place(info.outer, on: screen.frame, k: k())
        let resized = frame.size != item.frame.size
        item.frame = frame
        item.view.crop = .init(outer: info.outer, rect: info.rect, rounded: !info.maximized)
        // Окно и его картинка сдвигаются вместе.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        item.panel.setFrame(frame, display: false)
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
        items.values.forEach(close)
        items = [:]
        sweep()
    }

    func show() {
        let top = order.first { items[$0].map { !$0.info.popup } ?? false }
        if let item = items[front] ?? top.flatMap({ items[$0] }) { item.panel.makeKeyAndOrderFront(nil) }
    }
    func contains(_ p: NSPoint) -> Bool {
        items.values.contains { !$0.info.minimized && GuestDesktop.place($0.info.rect, on: screen.frame, k: k()).contains(p) }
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
