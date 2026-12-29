import AppKit
import OknoCore

struct GuestApp: Identifiable, Hashable { let name: String, path: String; var id: String { path } }

/// Что происходит внутри Windows: присылает агент раз в пару секунд.
struct GuestStats: Equatable { var cpu = 0, memoryUsed = 0.0, memoryTotal = 0.0, diskFree = 0.0, diskTotal = 0.0 }

/// Работающая машина: экран, окна и связь с агентом.
@MainActor
final class Session: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var mode: ViewMode = .window
    @Published private(set) var agentConnected = false
    @Published private(set) var apps: [GuestApp] = []
    @Published private(set) var preview: CGImage?
    @Published private(set) var transfer: String?

    @Published private(set) var sharesProblem: String?
    @Published private(set) var icons: [String: NSImage] = [:]
    @Published private(set) var stats: GuestStats?
    @Published private(set) var cpuHistory: [Int] = []
    @Published private(set) var graphics = ""
    /// Окно закрыто: что делать, решает владелец сеанса.
    var closed: () -> Void = {}
    /// Выполняется, когда в Windows заработает агент (или подключатся папки Mac).
    private var onAgent: [() -> Void] = [], onShares: [() -> Void] = []
    private var sharesReady = false
    private var export: DragExport?
    private var iconRequests: [String: (CGImage?) -> Void] = [:]
    private(set) var notificationsProblem: String?
    @Published private(set) var usb: Set<String> = []
    /// Когда в Windows последний раз что-то делали.
    private(set) var lastUse = Date()
    /// Windows уснула без дела; первое движение мыши над ней зовёт wake.
    var asleep = false { didSet { if asleep != oldValue { updateTitle() } } }
    var wake: () -> Void = {}
    /// Разрешение или масштаб выбрали в самой Windows.
    var screenChosen: (ScreenSize?, Int, _ coherence: Bool) -> Void = { _, _, _ in }

    private(set) var vm: VMConfig
    private let shares: SharedFolderServer?
    private let report: (String) -> Void
    private let framebuffer = Framebuffer()
    private let view: DisplayView
    private let window: NSWindow
    private var guests: GuestWindows?
    private var desktop: [String: Any]?
    private var startApp: StartApp?
    private var frameWidth = 0
    private var client: GuestDisplay?
    private let is3D: Bool
    private var cursors: [String: NSCursor] = [:]
    private var windowedFrame: NSRect?
    private var agent: AgentServer.Link?
    private var timers: [Timer] = []
    private var pasteboardCount = NSPasteboard.general.changeCount
    private var resizeWork: DispatchWorkItem?
    private var resizeCheck: Task<Void, Never>?
    private var ended = false
    private var wantedMode: ViewMode
    private let redraw = Coalescer()

    init(vm: VMConfig, socket: String, shares: SharedFolderServer?, is3D: Bool, mode start: ViewMode? = nil, report: @escaping (String) -> Void) throws {
        self.vm = vm
        self.report = report
        self.shares = shares
        self.is3D = is3D
        wantedMode = start ?? vm.mode
        view = try DisplayView(framebuffer: framebuffer)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = vm.name
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 640, height: 400)
        window.delegate = self
        window.center()
        window.contentView = view
        view.draggedOut = { [weak self] in self?.agent?.send(["t": "dragout"]) }
        view.dropFiles = { [weak self] in self?.touch(); self?.send(files: $0) }
        view.used = { [weak self] in self?.touch() }
        applySettings(vm)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        Task { await connect(socket) }
        checkFolderAccess()
        every(0.5) { $0.checkPasteboard() }
        every(30) { $0.syncClock() }
        // Только для проверок: последний кадр Windows в файл.
        if let path = ProcessInfo.processInfo.environment["OKNO_FRAME"] {
            every(2) { if let image = $0.framebuffer.snapshot(maxWidth: 1600) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) } }
        }
        every(2) { if NSApp.windows.contains(where: { $0.identifier?.rawValue == "main" && $0.isVisible }) { $0.preview = $0.framebuffer.snapshot(maxWidth: 1000) } }
    }

    private func every(_ interval: TimeInterval, _ action: @escaping @MainActor (Session) -> Void) {
        timers.append(Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        })
    }

    /// Человек пользуется Windows: отсчёт до паузы начинается заново.
    func touch() {
        lastUse = Date()
        if asleep { wake() }
    }
    /// Без человека Windows может быть занята: качать, считать, играть музыку, обслуживать сеть.
    var canSleep: Bool {
        agentConnected && transfer == nil && usb.isEmpty && !vm.bridged && vm.forwards.isEmpty
            && Idle.shouldPause(after: vm.pauseAfter, idle: Date().timeIntervalSince(lastUse), cpu: cpuHistory)
    }
    /// Только для проверок: настоящий щелчок по окну или смена его размера.
    func debug(_ what: String) {
        if what == "wide" { window.setContentSize(NSSize(width: 1400, height: 800)); return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: 300, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        }
    }
    /// Часы Windows стоят, пока она на паузе или Mac спит.
    func syncClock() { if !asleep { agent?.send(AgentServer.time) } }
    private func updateTitle() { window.title = asleep ? "\(vm.name) — на паузе, щёлкните, чтобы продолжить" : vm.name }

    func applySettings(_ vm: VMConfig) {
        let old = self.vm
        self.vm = vm
        updateTitle()
        view.commandIsControl = vm.commandIsControl
        let oldScale = view.scale
        view.scale = vm.retina ? window.backingScaleFactor : 1
        guests?.views.forEach { $0.commandIsControl = vm.commandIsControl; $0.scale = view.scale }
        agent?.send(["t": "clipboard", "on": vm.clipboard])
        agent?.send(["t": "notify", "on": vm.notifications])
        refreshVolumes()
        if mode == .coherence { sendCoherence(true) }
        if view.scale != oldScale || vm.screenSize != old.screenSize || vm.screenScale != old.screenScale || vm.coherenceScale != old.coherenceScale { resizeGuest() }
    }

    private func connect(_ socket: String) async {
        let fb = framebuffer, redraw = redraw
        let show: @Sendable () -> Void = { [weak self] in redraw.schedule { MainActor.assumeIsolated { self?.newFrame() } } }
        let cursor: (RFBClient.Cursor) -> Void = { [weak self] c in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; self.view.setCursor(c); self.shareCursor() } }
        }
        let open: () throws -> GuestDisplay
        if is3D {
            let handler = SpiceClient.Handler(
                surface: { fb.attach($0, $1, $2) },
                draw: { fb.blit($0, $1, $2, $3, done: $4, shown: show) },
                cursor: { c in if c.width > 0 { cursor(c) } })
            open = { try SpiceClient(socket: socket, handler: handler) }
        } else {
            let handler = RFBClient.Handler(
                resized: { fb.resize($0, $1) },
                pixels: { fb.write($0, $1, $2, $3, $4) },
                copied: { fb.copy($0, $1, $2, $3, $4, $5) },
                frame: show, cursor: cursor, closed: {})
            open = { try RFBClient(socket: socket, handler: handler) }
        }
        // QEMU открывает сокет через доли секунды после запуска.
        for _ in 0..<100 where !ended {
            if let new = try? open() {
                client = new
                view.client = new
                resizeGuest()
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if !ended { report("Не удалось подключиться к экрану машины.") }
    }

    private func newFrame() {
        guard let guests else { view.setNeedsRender(); return }
        // Сменилось разрешение: места окон пересчитываем под новый кадр.
        if let t = framebuffer.texture, frameWidth != t.width { frameWidth = t.width; showGuests() }
        guests.views.forEach { $0.setNeedsRender() }
    }
    private func shareCursor() { guests?.views.forEach { $0.setCursor(view.cursor) } }

    func end() {
        ended = true
        timers.forEach { $0.invalidate() }
        resizeWork?.cancel()
        resizeCheck?.cancel()
        client?.close()
        view.stop()
        agent?.close()
        guests?.closeAll()
        startApp?.quit()
        window.delegate = nil
        window.close()
    }

    // MARK: Режимы

    var coherenceProblem: String? {
        agentConnected ? nil : "Coherence включится, когда в Windows запустится агент Okno."
    }

    /// Флешки Mac видны в Windows рядом с общими папками.
    func refreshVolumes(without gone: URL? = nil) {
        guard let shares else { return }
        let disks = vm.sharesVolumes ? USBVolumes.mounted().filter { $0.standardizedFileURL != gone?.standardizedFileURL } : []
        do { try shares.show(volumes: disks) } catch { report("Флешка не видна в Windows: \(error.localizedDescription)") }
    }

    /// Пока владелец не ответил на запрос macOS, чтение папки стоит, и вместе с ним ждёт Windows.
    private func checkFolderAccess() {
        guard shares != nil else { return }
        let paths = vm.shares.map(\.path), text = "macOS ждёт вашего ответа: разрешите Okno доступ к папкам. До этого папки Mac в Windows не откроются."
        let check = Task.detached { for path in paths { _ = try? FileManager.default.contentsOfDirectory(atPath: path) } }
        Task { [weak self] in
            let reminder = Task { [weak self] in
                try await Task.sleep(for: .seconds(4))
                self?.sharesProblem = text
            }
            await check.value
            reminder.cancel()
            if self?.sharesProblem == text { self?.sharesProblem = nil }
        }
    }

    /// Открывает файлы Mac программой Windows.
    func open(files: [URL]) {
        guard let shares else { report("Чтобы открывать файлы в Windows, включите общие папки в настройках машины."); return }
        let work: () -> Void = { [weak self] in
            Task {
                do {
                    let paths = try await Task.detached { try shares.windowsPaths(for: files, readOnly: true) }.value
                    self?.agent?.send(["t": "open", "paths": paths])
                } catch { self?.report(error.localizedDescription) }
            }
        }
        touch()
        if agent != nil, sharesReady { work() } else { onShares.append(work) }
    }
    func launch(path: String) {
        let work: () -> Void = { [weak self] in self?.agent?.send(["t": "launch", "path": path]) }
        touch()
        if agent != nil { work() } else { onAgent.append(work) }
    }
    func bigIcon(_ path: String) async -> CGImage? {
        guard let agent, iconRequests[path] == nil else { return nil }
        return await withCheckedContinuation { c in
            iconRequests[path] = { c.resume(returning: $0) }
            agent.send(["t": "bigicon", "path": path])
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.iconRequests.removeValue(forKey: path)?(nil) }
        }
    }
    func usb(_ device: USBDevice, on: Bool, socket: String) async {
        do {
            try await Task.detached { if on { try device.attach(socket: socket) } else { try device.detach(socket: socket) } }.value
            if on { usb.insert(device.id) } else { usb.remove(device.id) }
        } catch { report(error.localizedDescription) }
    }

    var isKey: Bool { guests?.isKey ?? window.isKeyWindow }

    func show() {
        touch()
        if let guests { guests.show() } else { window.makeKeyAndOrderFront(nil) }
        NSApp.activate()
    }

    func setMode(_ new: ViewMode) {
        touch()
        wantedMode = new
        guard new != mode else { return }
        if new == .coherence, !agentConnected { return }
        if mode == .fullscreen, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)   // продолжим в windowDidExitFullScreen
            return
        }
        if mode == .coherence { leaveCoherence() }
        if mode == .picture { leavePicture() }
        switch new {
        case .window: mode = .window; show()
        case .fullscreen: show(); window.toggleFullScreen(nil)
        case .coherence: enterCoherence()
        case .picture: enterPicture()
        }
    }

    /// Небольшое окно поверх всех программ.
    private func enterPicture() {
        windowedFrame = window.frame
        let screen = (window.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let width = min(560, screen.width / 3), height = (width * view.contentRect.height / max(1, view.contentRect.width)).rounded()
        mode = .picture
        window.contentMinSize = NSSize(width: 240, height: 150)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.titlebarAppearsTransparent = true
        window.makeKeyAndOrderFront(nil)
        window.setFrame(NSRect(x: screen.maxX - width - 20, y: screen.minY + 20, width: width, height: height + 28), display: true, animate: true)
    }
    private func leavePicture() {
        mode = .window
        window.level = .normal
        window.collectionBehavior = [.fullScreenPrimary]
        window.titlebarAppearsTransparent = false
        window.contentMinSize = NSSize(width: 640, height: 400)
        if let windowedFrame { window.setFrame(windowedFrame, display: true, animate: true) }
    }

    private func enterCoherence() {
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let k: () -> CGFloat = { [weak self] in
            guard let self, let t = self.framebuffer.texture else { return 1 }
            return CGFloat(t.width) / screen.frame.width
        }
        guests = GuestWindows(screen: screen, k: k, make: { [weak self] in self?.guestView(k) }, tell: { [weak self] in self?.agent?.send($0) })
        mode = .coherence
        window.orderOut(nil)
        startApp = StartApp(vm: vm, apps: apps)
        sendCoherence(true)
        resizeGuest()
    }

    /// Вид для одного окна Windows.
    private func guestView(_ k: @escaping () -> CGFloat) -> DisplayView? {
        guard let new = try? DisplayView(framebuffer: framebuffer, single: true), let guests else { return nil }
        let screen = guests.screen.frame
        new.crop = .init(outer: .zero, rect: .zero, rounded: true)
        new.client = client
        new.scale = view.scale
        new.commandIsControl = vm.commandIsControl
        new.used = view.used
        new.dropFiles = view.dropFiles
        new.draggedOut = view.draggedOut
        new.setCursor(view.cursor)
        new.locate = { [weak self] p in
            self?.framebuffer.texture.map { GuestDesktop.point(p, on: screen, k: k(), frame: CGSize(width: $0.width, height: $0.height)) }
        }
        new.hits = { [weak self] in self?.guests?.contains($0) ?? false }
        return new
    }

    private func leaveCoherence() {
        sendCoherence(false)
        guests?.closeAll()
        guests = nil
        desktop = nil
        startApp?.quit()
        startApp = nil
        mode = .window
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        view.render()
        resizeGuest()
    }

    private func showGuests() {
        guard let guests, let desktop, let t = framebuffer.texture,
              let new = GuestDesktop(desktop, frame: CGSize(width: t.width, height: t.height)) else { return }
        guests.update(new)
    }

    /// Команда значка «Пуск» в Dock.
    func start(_ command: String) {
        touch()
        NSApp.activate()
        switch command {
        case "menu": press([KeyMap.windows])
        case "explorer": launch(path: "explorer.exe")
        case "settings": launch(path: "ms-settings:")
        case "tasks": launch(path: "taskmgr.exe")
        case "leave": setMode(.window)
        default: if let n = Int(command), apps.indices.contains(n) { launch(path: apps[n].path) }
        }
    }

    private func sendCoherence(_ on: Bool) {
        var insets = [0, 0, 0, 0]
        if let screen = guests?.screen ?? window.screen ?? NSScreen.main {
            let f = screen.frame, v = screen.visibleFrame, k = view.scale
            insets = [v.minX - f.minX, f.maxY - v.maxY, f.maxX - v.maxX, v.minY - f.minY].map { Int(($0 * k).rounded()) }
        }
        debugLog("coherence \(on) insets \(insets)")
        agent?.send(["t": "coherence", "on": on, "taskbar": vm.showTaskbar, "insets": insets])
    }

    /// Просим Windows взять разрешение, равное размеру вида.
    private func resizeGuest() {
        resizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                // В маленьком окне Windows сохраняет разрешение, картинка просто уменьшается.
                guard let self, !self.ended, self.mode != .picture else { return }
                let k = self.view.scale, area = self.guests?.screen.frame.size ?? self.view.bounds.size
                let (w, h, zoom) = self.vm.guestScreen(width: area.width, height: area.height, k: k, coherence: self.mode == .coherence)
                guard w >= 640, h >= 400 else { return }
                debugLog("size \(w)x\(h) k \(k) agent \(self.agent != nil)")
                self.client?.requestSize(width: w, height: h)
                self.resizeCheck?.cancel()
                self.resizeCheck = Task { [weak self] in
                    for attempt in 0..<4 {
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled, let self, let agent = self.agent else { return }
                        agent.send(["t": "resize", "w": w, "h": h, "scale": zoom])
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled else { return }
                        if let t = self.framebuffer.texture, t.width == w, t.height == h { return }
                        debugLog("size not applied, attempt \(attempt)")
                        // Только что установленный драйвер замечает лишь изменение размера.
                        self.client?.requestSize(width: w - 8, height: h)
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled else { return }
                        self.client?.requestSize(width: w, height: h)
                    }
                }
            }
        }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func windowDidResize(_ n: Notification) { resizeGuest() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); return false }
        if mode == .picture { setMode(.window); return false }
        window.orderOut(nil)
        closed()
        return false
    }
    func windowDidBecomeKey(_ n: Notification) { touch() }
    func windowDidResignKey(_ n: Notification) { view.releaseKeys() }
    func windowDidEnterFullScreen(_ n: Notification) { mode = .fullscreen; wantedMode = .fullscreen }
    func windowDidExitFullScreen(_ n: Notification) {
        mode = .window
        if wantedMode == .coherence { setMode(.coherence) } else { wantedMode = .window }
    }

    // MARK: Агент

    func attach(_ link: AgentServer.Link) {
        agent?.close()
        agent = link
        agentConnected = true
        touch()
        syncClock()
        link.send(["t": "clipboard", "on": vm.clipboard])
        // Драйвер с 3D рисует указатель внутри кадра, и он отстаёт. Поэтому указатель показывает macOS.
        link.send(["t": "cursor", "on": is3D])
        if let shares { link.send(shares.message) }
        link.send(["t": "notify", "on": vm.notifications])
        resizeGuest()
        let work = onAgent
        onAgent = []
        work.forEach { $0() }
        if mode == .coherence { sendCoherence(true) }
        else if wantedMode != mode { setMode(wantedMode) }
    }

    func detach(_ link: AgentServer.Link) {
        guard agent === link else { return }
        agent = nil
        agentConnected = false
        sharesReady = false
        export?.fail(OknoError("Связь с Windows прервалась"))
        stats = nil
        if is3D { view.setCursor(NSCursor.arrow) }
        // Windows перезагружается: показываем обычное окно, потом вернёмся в Coherence.
        if mode == .coherence { leaveCoherence(); wantedMode = .coherence }
    }

    func handle(_ m: [String: Any]) {
        if !["icon", "apps"].contains(m["t"] as? String) { debugLog("<- " + String(decoding: (try? JSONSerialization.data(withJSONObject: m)) ?? Data(), as: UTF8.self).prefix(300)) }
        switch m["t"] as? String {
        case "windows":
            guard mode == .coherence else { return }
            desktop = m
            showGuests()
        case "apps":
            apps = (m["list"] as? [[String]] ?? []).filter { $0.count == 2 }.map { GuestApp(name: $0[0], path: $0[1]) }
            startApp?.save(apps)
        case "icon":
            if let path = m["path"] as? String, let data = (m["png"] as? String).flatMap({ Data(base64Encoded: $0) }) { icons[path] = NSImage(data: data) }
        case "stats":
            func n(_ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
            stats = GuestStats(cpu: Int(n("cpu")), memoryUsed: n("used"), memoryTotal: n("total"), diskFree: n("free"), diskTotal: n("disk"))
            cpuHistory = (cpuHistory + [Int(n("cpu"))]).suffix(60)
            graphics = m["gpu"] as? String ?? ""
            if m["active"] as? Bool == true { lastUse = Date() }   // звук или видео
        case "screen":
            guard let w = m["w"] as? Int, let h = m["h"] as? Int, let zoom = m["scale"] as? Int, w >= 640, h >= 400 else { return }
            // Вместе с разрешением запоминаем и масштаб, который человек при этом видит.
            screenChosen(m["size"] as? Bool == true ? ScreenSize(width: w, height: h) : nil, zoom, mode == .coherence)
        case "cursor": guestCursor(m)
        case "shares":
            let code = (m["error"] as? NSNumber)?.intValue ?? 0
            sharesReady = code == 0
            if sharesReady { let work = onShares; onShares = []; work.forEach { $0() } }
            sharesProblem = code == 0 ? nil : "Windows не подключила папки Mac: \(m["text"] as? String ?? "") (\(code))"
        case "clip":
            guard vm.clipboard else { return }
            if let text = m["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text.replacingOccurrences(of: "\r\n", with: "\n"), forType: .string)
            } else if let png = (m["png"] as? String).flatMap({ Data(base64Encoded: $0) }) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
            }
            pasteboardCount = NSPasteboard.general.changeCount
        case "bigicon":
            guard let path = m["path"] as? String, let done = iconRequests.removeValue(forKey: path) else { return }
            let data = (m["png"] as? String).flatMap { Data(base64Encoded: $0) }
            done(data.flatMap { NSBitmapImageRep(data: $0)?.cgImage })
        case "toast":
            // Когда окно Windows и так перед глазами, второе уведомление ни к чему.
            guard vm.notifications, !isKey, let texts = m["texts"] as? [String] else { return }
            Toasts.shared.show(app: m["app"] as? String ?? vm.name, texts: texts, vm: vm.id)
        case "notifyaccess":
            notificationsProblem = m["status"] as? String == "Allowed" ? nil : "Windows не разрешила читать уведомления: \(m["status"] as? String ?? "")"
        case "drag":
            let items = (m["items"] as? [[Any]] ?? []).compactMap { i -> DragExport.Item? in
                guard i.count == 2, let name = i[0] as? String, !name.isEmpty, !name.contains("/"), name != "..", name != "." else { return nil }
                return .init(name: name, folder: i[1] as? Bool ?? false)
            }
            guard !items.isEmpty else { return }
            let export = DragExport { [weak self] in self?.agent?.send(["t": "dragfetch"]) }
            self.export = export
            (guests?.views.first(where: \.isDragging) ?? view).continueDrag(items, source: export)
        case "files":
            guard let files = shares?.received(m["id"] as? String ?? ""), !files.isEmpty else { return }
            if m["action"] as? String == "drag" { export?.received(files); return }
            if m["action"] as? String == "print" {
                do { try Printing.open(files[0], directly: vm.printsDirectly, title: "Печать из Windows") } catch { report(error.localizedDescription) }
                try? FileManager.default.removeItem(at: files[0])
                return
            }
            if m["action"] as? String == "open" { files.forEach(openOnMac) }
            else if vm.clipboard {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(files as [NSURL])
                pasteboardCount = NSPasteboard.general.changeCount
            }
        case "note": if let text = m["text"] as? String { export?.fail(OknoError(text)); report(text) }
        default: break
        }
    }

    private func guestCursor(_ m: [String: Any]) {
        let id = m["id"] as? String ?? ""
        if let png = (m["png"] as? String).flatMap({ Data(base64Encoded: $0) }), let rep = NSBitmapImageRep(data: png) {
            // Указатель Windows занимает 32 точки при любом масштабе экрана.
            let k = CGFloat(rep.pixelsWide) / 32
            let image = NSImage(size: NSSize(width: 32, height: CGFloat(rep.pixelsHigh) / k))
            image.addRepresentation(rep)
            func n(_ key: String) -> CGFloat { CGFloat((m[key] as? NSNumber)?.doubleValue ?? 0) / k }
            cursors[id] = NSCursor(image: image, hotSpot: NSPoint(x: n("x"), y: n("y")))
        }
        // Пустой id — указатель рисует сама программа Windows, он уже есть в кадре.
        view.setCursor(Self.macCursor(id) ?? cursors[id] ?? NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero))
        shareCursor()
    }

    /// Обычные указатели берём у macOS: они чёткие на экране Retina.
    private static func macCursor(_ id: String) -> NSCursor? {
        switch id {
        case "32512": return .arrow
        case "ibeam": return .iBeam
        case "32515": return .crosshair
        case "32649": return .pointingHand
        case "32648": return .operationNotAllowed
        case "32644": return .resizeLeftRight
        case "32645": return .resizeUpDown
        default: break
        }
        if #available(macOS 15.0, *) {
            if id == "32642" { return .frameResize(position: .topLeft, directions: .all) }
            if id == "32643" { return .frameResize(position: .topRight, directions: .all) }
        }
        return nil
    }

    /// Команда агенту без ответа, например освобождение места на диске.
    func ask(_ message: [String: Any]) { agent?.send(message) }
    /// Сочетание клавиш кодами набора 1.
    func press(_ codes: [UInt32]) {
        codes.forEach { client?.key($0, down: true) }
        codes.reversed().forEach { client?.key($0, down: false) }
    }
    func screenshot() -> CGImage? { framebuffer.snapshot() }

    func launch(_ app: GuestApp) { launch(path: app.path); show() }

    private func checkPasteboard() {
        let board = NSPasteboard.general
        guard agent != nil, board.changeCount != pasteboardCount else { return }
        pasteboardCount = board.changeCount
        // Менеджеры паролей помечают секреты: их в Windows не передаём.
        let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].map { NSPasteboard.PasteboardType($0) }
        guard vm.clipboard, board.availableType(from: secret) == nil else { return }
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            guard let shares else { return }
            let count = pasteboardCount
            Task {
                let paths = try? await Task.detached { try shares.windowsPaths(for: files) }.value
                if let paths, count == pasteboardCount { agent?.send(["t": "clip", "files": paths]) }
            }
            return
        }
        if board.availableType(from: [.string]) == nil, let png = Self.png(board), png.count <= 20 << 20 {
            agent?.send(["t": "clip", "png": png.base64EncodedString()])
            return
        }
        guard let text = board.string(forType: .string), text.utf8.count <= 4_000_000 else { return }
        let windows = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        agent?.send(["t": "clip", "text": windows])
    }

    private static func png(_ board: NSPasteboard) -> Data? {
        if let png = board.data(forType: .png) { return png }
        guard let tiff = board.data(forType: .tiff) else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    /// Документ из Windows открывается программой Mac по умолчанию. Это копия, поэтому только для чтения:
    /// программа предложит «Сохранить как», и правки не потеряются незаметно.
    private static let documents: Set<String> = ["xlsx", "xls", "xlsm", "csv", "ods", "docx", "doc", "odt", "pptx", "ppt", "odp",
                                                 "pages", "numbers", "key", "pdf", "rtf", "txt", "png", "jpg", "jpeg", "gif", "tiff", "heic"]
    private func openOnMac(_ file: URL) {
        // Программы и скрипты из Windows на Mac не запускаем.
        guard Self.documents.contains(file.pathExtension.lowercased()) else {
            report("«\(file.lastPathComponent)» не открыт: Okno открывает на Mac только документы.")
            return
        }
        let fm = FileManager.default
        do {
            let folder = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("local.okno.app/Из Windows/\(UUID().uuidString.prefix(8))")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(file.lastPathComponent)
            try fm.moveItem(at: file, to: copy)
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
            if !NSWorkspace.shared.open(copy) { report("На Mac нет программы для «\(file.lastPathComponent)».") }
        } catch { report(error.localizedDescription) }
    }

    /// Файлы попадают на рабочий стол Windows.
    func send(files: [URL]) {
        guard let agent else { report("Файлы можно передать, когда в Windows работает агент Okno."); return }
        Task {
            for url in files {
                do {
                    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw OknoError("«\(url.lastPathComponent)» — папка. Сожмите её в архив и перетащите снова.")
                    }
                    transfer = url.lastPathComponent
                    let id = UUID().uuidString
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    var chunk = try await Self.read(file)
                    while true {
                        guard self.agent === agent else { throw OknoError("Связь с Windows прервалась, файл не передан.") }
                        let next = chunk.isEmpty ? Data() : try await Self.read(file)
                        let message: [String: Any] = ["t": "file", "id": id, "name": url.lastPathComponent,
                                                      "data": chunk.base64EncodedString(), "last": next.isEmpty]
                        await withCheckedContinuation { c in agent.send(message) { c.resume() } }
                        if next.isEmpty { break }
                        chunk = next
                    }
                } catch { report(error.localizedDescription) }
            }
            transfer = nil
        }
    }
    private nonisolated static func read(_ file: FileHandle) async throws -> Data {
        try file.read(upToCount: 1 << 20) ?? Data()
    }
}

/// Не даёт кадрам копиться в главной очереди.
final class Coalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = false
    func schedule(_ work: @escaping () -> Void) {
        guard lock.withLock({ if pending { return false }; pending = true; return true }) else { return }
        DispatchQueue.main.async { [self] in
            lock.withLock { pending = false }
            work()
        }
    }
}
