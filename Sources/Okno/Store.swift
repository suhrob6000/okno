import AppKit
import OknoCore

enum RunState { case off, running, paused }

@MainActor
final class Store: ObservableObject {
    @Published var vms: [VMConfig] = []
    @Published var states: [UUID: RunState] = [:] { didSet { if states != oldValue { statesChanged() } } }
    @Published var snapshots: [UUID: [Snapshot]] = [:]
    @Published var qemu = QEMU.locate()
    @Published var error: String?
    @Published var busy: String?

    @Published private(set) var sessions: [UUID: Session] = [:]
    private var processes: [UUID: Process] = [:]
    private let server = AgentServer()
    private var activity: NSObjectProtocol?
    private let root: URL

    init() {
        root = ProcessInfo.processInfo.environment["OKNO_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Okno", isDirectory: true)
        load()
        server.authorize = { [weak self] token in
            MainActor.assumeIsolated { self?.vm(token).map { self?.sessions[$0.id] != nil } ?? false }
        }
        server.received = { [weak self] link, message in
            MainActor.assumeIsolated { self?.received(link, message) }
        }
        server.disconnected = { [weak self] link in
            MainActor.assumeIsolated {
                guard let self, let vm = self.vm(link.token) else { return }
                self.sessions[vm.id]?.detach(link)
            }
        }
        server.failed = { [weak self] text in
            MainActor.assumeIsolated { self?.error = "Связь с агентом Windows не работает: \(text)" }
        }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pauseIdle() } }
        Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.snapshotDaily() } }
        let disks = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            disks.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.sessions.values.forEach { $0.refreshVolumes() } } }
        }
        disks.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.sessions.values.forEach { $0.refreshVolumes(without: url) } }
        }
        Toasts.shared.start()
        Toasts.shared.opened = { [weak self] id in if let vm = self?.vms.first(where: { $0.id == id }) { self?.open(vm) } }
        do { try server.start() } catch { self.error = "Связь с агентом Windows не работает: \(error.localizedDescription)" }
    }

    private func vm(_ token: String?) -> VMConfig? { { let same = vms.filter { $0.token == token }; return same.first { sessions[$0.id] != nil } ?? same.first }() }

    private func received(_ link: AgentServer.Link, _ message: [String: Any]) {
        guard var vm = vm(link.token), let session = sessions[vm.id] else { return }
        if message["t"] as? String == "hello" {
            // Агент запускается после установки, значит, образ Windows больше не нужен.
            if vm.installing {
                vm.installing = false
                if message["gpu"] as? Bool == true { vm.display = .virtio }
                save(vm)
                // Новый драйвер экрана работает только с другой видеокартой, поэтому Windows запускается заново.
                if vm.display == .virtio { restart(vm) }
            } else if restarting.contains(vm.id) { restart(vm) }   // Windows успела перезагрузиться сама и запрос пропустила
            session.attach(link)
        } else { session.handle(message) }
    }

    /// Образы из папки Images подставляются в окно создания.
    func suggestImages(for vm: inout VMConfig) {
        let folder = root.appendingPathComponent("Images")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".iso") }.sorted()
        func pick(_ test: (String) -> Bool) -> String? {
            files.last { test($0.lowercased()) }.map { folder.appendingPathComponent($0).path }
        }
        vm.windowsISO = vm.windowsISO ?? pick { $0.hasPrefix("win") && $0.contains("arm64") }
        vm.driversISO = vm.driversISO ?? pick { $0.hasPrefix("virtio-win") }
    }

    func paths(_ vm: VMConfig) -> VMPaths { VMPaths(root: root, id: vm.id) }
    func state(_ vm: VMConfig) -> RunState { states[vm.id] ?? .off }
    var hasRunning: Bool { !processes.isEmpty }

    private func load() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        vms = folders.compactMap {
            guard let data = try? Data(contentsOf: $0.appendingPathComponent("config.json")) else { return nil }
            return try? JSONDecoder().decode(VMConfig.self, from: data)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(_ vm: VMConfig) {
        do {
            try JSONEncoder().encode(vm).write(to: paths(vm).config, options: .atomic)
            if let i = vms.firstIndex(where: { $0.id == vm.id }) { vms[i] = vm } else { vms.append(vm) }
            sessions[vm.id]?.applySettings(vm)
        } catch { self.error = error.localizedDescription }
    }

    private func background<T: Sendable>(_ label: String, _ work: @escaping @Sendable () throws -> T) async -> T? {
        busy = label
        defer { busy = nil }
        do { return try await Task.detached(operation: work).value }
        catch { self.error = error.localizedDescription; return nil }
    }

    func create(_ vm: VMConfig) async -> Bool {
        guard let qemu, let iso = vm.windowsISO else { return false }
        let paths = paths(vm)
        let done: Void? = await background("Создаю машину…") {
            guard try ISOCheck.isARM64(iso) else {
                throw OknoError("Это образ не для ARM64. На Apple Silicon нужен образ Windows 11 ARM64.")
            }
            do { try qemu.createFiles(for: vm, paths: paths) }
            catch { try? FileManager.default.removeItem(at: paths.folder); throw error }
        }
        guard done != nil else { return false }
        save(vm)
        return true
    }

    /// Драйвер Windows узнаёт размер монитора только при запуске машины.
    private static func guestScreen(_ vm: VMConfig) -> (width: Int, height: Int)? {
        guard let screen = NSScreen.main else { return nil }
        let k = vm.retina ? screen.backingScaleFactor : 1
        let w = Int(screen.frame.width * k) / 8 * 8, h = Int(screen.frame.height * k) / 2 * 2
        return w >= 640 && h >= 400 ? (w, h) : nil
    }

    /// discard: всё, что изменится за этот сеанс, пропадёт после выключения.
    func start(_ vm: VMConfig, discard: Bool = false, mode: ViewMode? = nil, then ready: ((Session) -> Void)? = nil) {
        guard qemu != nil, processes[vm.id] == nil, starting.insert(vm.id).inserted else { return }
        Task {
            defer { starting.remove(vm.id) }
            guard await allowed(vm) else { return }
            var bridge = false
            if vm.bridged, !vm.installing {
                let socket = paths(vm).network.path
                do { try await Task.detached { try Bridge.open(socket: socket) }.value; bridge = true }
                catch { self.error = "Windows запущена без отдельного адреса в сети. \(error.localizedDescription)" }
            }
            launch(vm, discard: discard, mode: mode, bridge: bridge)
            if let session = sessions[vm.id] { ready?(session) }
        }
    }

    // MARK: Защита

    private var starting: Set<UUID> = []
    /// Машины, для которых владелец Mac уже подтвердил себя. Закрыли окно — спросим снова.
    @Published private var unlocked: Set<UUID> = []
    func isLocked(_ vm: VMConfig) -> Bool { vm.needsAuth && !unlocked.contains(vm.id) }
    func allowed(_ vm: VMConfig) async -> Bool {
        guard isLocked(vm) else { return true }
        guard await Owner.confirm("открыть «\(vm.name)»") else { return false }
        unlocked.insert(vm.id)
        return true
    }
    func setProtection(_ on: Bool, _ vm: VMConfig) {
        Task {
            guard await Owner.confirm(on ? "защитить «\(vm.name)»" : "снять защиту с «\(vm.name)»"),
                  var new = vms.first(where: { $0.id == vm.id }) else { return }
            new.needsAuth = on
            unlocked.insert(vm.id)
            save(new)
        }
    }

    // MARK: Программы Windows на Mac

    /// Запускает Windows, если нужно, и открывает программу в Coherence.
    func launch(address: URL) {
        // Только в проверочной сборке: сообщение агенту или создание значка.
        if LauncherApps.scheme != "okno", ProcessInfo.processInfo.environment["OKNO_DEBUG"] != nil, let text = address.query?.removingPercentEncoding {
            for (id, session) in sessions {
                if address.host == "agent", let m = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { session.ask(m) }
                if address.host == "mode", let mode = ViewMode(rawValue: text) { session.setMode(mode) }
                if address.host == "window" { session.debug(text) }
                if address.host == "pin", let vm = vms.first(where: { $0.id == id }), let app = session.apps.first(where: { $0.name == text }) { Task { await pin(app, vm, dock: false) } }
            }
            return
        }
        if address.host == "start" {
            // Только показ и запуск того, что Windows сама прислала в списке программ.
            guard let id = UUID(uuidString: address.deletingLastPathComponent().lastPathComponent), let session = sessions[id],
                  let vm = vms.first(where: { $0.id == id }), !isLocked(vm) else { return }
            if state(vm) == .paused { resume(vm) }
            session.start(address.lastPathComponent)
            return
        }
        guard address.host == "launch", let id = UUID(uuidString: address.lastPathComponent) else { return }
        guard let vm = vms.first(where: { $0.pinned.contains { $0.id == id } }), let launcher = vm.pinned.first(where: { $0.id == id }) else {
            error = "Эта программа больше не связана с Okno. Удалите её значок и создайте новый."
            return
        }
        run(vm, mode: .coherence) { $0.launch(path: launcher.path) }
    }
    /// Открывает файлы Mac в Windows; если машин несколько, выбирает работающую.
    func open(files: [URL]) {
        let ready = vms.filter { !$0.installing }
        guard let vm = ready.first(where: { state($0) != .off }) ?? ready.first else { error = "Нет машины с установленной Windows."; return }
        run(vm) { $0.open(files: files) }
    }
    private func run(_ vm: VMConfig, mode: ViewMode? = nil, _ work: @escaping (Session) -> Void) {
        if state(vm) == .off { start(vm, mode: mode, then: work); return }
        Task {
            guard await allowed(vm), let session = sessions[vm.id] else { return }
            if state(vm) == .paused { resume(vm) }
            if let mode { session.setMode(mode) }
            session.show()
            work(session)
        }
    }
    func setMode(_ mode: ViewMode, _ vm: VMConfig) { Task { if await allowed(vm) { sessions[vm.id]?.setMode(mode) } } }
    func launch(_ app: GuestApp, _ vm: VMConfig) { run(vm) { $0.launch(path: app.path) } }
    func pin(_ app: GuestApp, _ vm: VMConfig, dock: Bool) async {
        guard let session = sessions[vm.id], var new = vms.first(where: { $0.id == vm.id }) else { return }
        do {
            let old = new.pinned.first { $0.path == app.path }
            var url = old.flatMap(LauncherApps.location)
            if url == nil {
                let launcher = old ?? Launcher(name: app.name, path: app.path)
                let small = session.icons[app.path].flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                let icon = await session.bigIcon(app.path) ?? small
                url = try LauncherApps.create(launcher, icon: icon)
                if old == nil { new.pinned.append(launcher); save(new) }
            }
            if dock { try LauncherApps.addToDock(url!) } else { NSWorkspace.shared.activateFileViewerSelecting([url!]) }
        } catch { self.error = error.localizedDescription }
    }
    func unpin(_ launcher: Launcher, _ vm: VMConfig) {
        do {
            try LauncherApps.remove(launcher)
            var new = vm
            new.pinned.removeAll { $0.id == launcher.id }
            save(new)
        } catch { self.error = error.localizedDescription }
    }

    // MARK: Ежедневные снимки

    private var snapshotting: Set<UUID> = []
    private var temporary: Set<UUID> = []   // запущены без сохранения изменений: снимок пропал бы вместе с ними
    private func snapshotDaily() { vms.filter { state($0) != .off }.forEach(snapshotDaily) }
    private func snapshotDaily(_ vm: VMConfig) {
        guard vm.dailySnapshots > 0, !vm.installing, !temporary.contains(vm.id), snapshotting.insert(vm.id).inserted else { return }
        let socket = paths(vm).socket.path, keep = vm.dailySnapshots, folder = paths(vm).folder
        Task {
            defer { snapshotting.remove(vm.id) }
            do {
                let list = try await Task.detached { () -> [Snapshot] in
                    // Сразу после запуска QEMU ещё открывает сокет.
                    for _ in 0..<120 { if (try? QMP.execute("query-status", socket: socket)) != nil { break }; try await Task.sleep(for: .milliseconds(500)) }
                    let plan = LiveSnapshots.plan(try LiveSnapshots.list(socket: socket), keep: keep)
                    if plan.create {
                        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
                        guard free > 20 << 30 else { throw OknoError("Ежедневный снимок пропущен: на Mac меньше 20 ГБ свободного места.") }
                        try LiveSnapshots.create(LiveSnapshots.prefix + Self.stamp(), socket: socket)
                    }
                    for old in plan.delete { try LiveSnapshots.delete(old.name, socket: socket) }
                    return try LiveSnapshots.list(socket: socket)
                }.value
                snapshots[vm.id] = list
            } catch { debugLog("snapshot: \(error)"); if processes[vm.id] != nil { self.error = error.localizedDescription } }
        }
    }
    nonisolated static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f.string(from: .now)
    }

    // MARK: USB

    func usb(_ device: USBDevice, on: Bool, _ vm: VMConfig) {
        guard let session = sessions[vm.id] else { return }
        let socket = paths(vm).socket.path
        Task { await session.usb(device, on: on, socket: socket) }
    }

    private func launch(_ vm: VMConfig, discard: Bool, mode: ViewMode?, bridge: Bool) {
        guard let qemu, processes[vm.id] == nil else { return }
        // У копии тот же ключ агента, что у оригинала.
        if let twin = vms.first(where: { $0.id != vm.id && $0.token == vm.token && processes[$0.id] != nil }) {
            error = "Сначала завершите работу «\(twin.name)»: это копия той же машины."
            return
        }
        for iso in [vm.installing ? vm.windowsISO : nil, vm.driversISO].compactMap({ $0 })
        where !FileManager.default.fileExists(atPath: iso) {
            error = "Не найден образ: \(iso)"
            return
        }
        let paths = paths(vm)
        try? FileManager.default.removeItem(at: paths.socket)
        try? FileManager.default.removeItem(at: paths.display)
        FileManager.default.createFile(atPath: paths.log.path, contents: nil)
        var server: SharedFolderServer?
        let engine = vm.accelerated && !vm.installing ? Engine3D.bundled : nil
        do {
            try AnswerFile.refresh(for: vm, paths: paths, gpu: engine?.driver)
            if !vm.shares.isEmpty, SharedFolderServer.isAvailable {
                server = try SharedFolderServer(folders: vm.shares, folder: paths.shares)
            }
        } catch { self.error = "Общие папки не подключены: \(error.localizedDescription)" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: engine?.launcher ?? qemu.system)
        process.arguments = qemu.arguments(for: vm, paths: paths, shares: server?.command, screen: Self.guestScreen(vm),
                                           engine: engine, refresh: min(120, NSScreen.main?.maximumFramesPerSecond ?? 60), discard: discard, bridge: bridge)
        if let engine {
            let cache = root.appendingPathComponent("Shaders")
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            process.environment = ProcessInfo.processInfo.environment.merging(engine.environment(cache: cache)) { $1 }
        }
        process.qualityOfService = .userInteractive   // быстрые ядра
        process.standardInput = FileHandle.nullDevice
        if let log = try? FileHandle(forWritingTo: paths.log) {
            process.standardOutput = log
            process.standardError = log
        }
        process.terminationHandler = { p in
            let status = p.terminationStatus
            Task { @MainActor in self.ended(vm, status: status) }
        }
        do {
            try process.run()
            processes[vm.id] = process
            states[vm.id] = .running
            sessions[vm.id] = try Session(vm: vm, socket: paths.display.path, shares: server, is3D: engine != nil, mode: mode) { [weak self] in self?.error = $0 }
            let id = vm.id
            sessions[id]?.closed = { [weak self] in self?.windowClosed(id) }
            sessions[id]?.wake = { [weak self] in self?.wake(id) }
            sessions[id]?.screenChosen = { [weak self] size, scale, coherence in
                guard let self, var new = self.vms.first(where: { $0.id == id }) else { return }
                if let size { new.screenSize = size }
                if coherence { new.coherenceScale = scale } else { new.screenScale = scale }
                self.save(new)
            }
            if vm.installing { pressAnyKey(paths.socket.path) }
            if discard { temporary.insert(vm.id) } else { temporary.remove(vm.id) }
            snapshotDaily(vm)
        } catch { self.error = error.localizedDescription }
    }

    private var restarting: Set<UUID> = []
    private func ended(_ vm: VMConfig, status: Int32) {
        defer {
            if restarting.remove(vm.id) != nil, status == 0, let fresh = vms.first(where: { $0.id == vm.id }) { start(fresh) }
        }
        processes[vm.id] = nil
        states[vm.id] = .off
        unlocked.remove(vm.id)
        sessions.removeValue(forKey: vm.id)?.end()
        let paths = paths(vm)
        try? FileManager.default.removeItem(at: paths.socket)
        SharedFolderServer.clear(paths.shares)   // там пароль этого запуска
        if status != 0 {
            let log = (try? String(contentsOf: paths.log, encoding: .utf8)) ?? ""
            error = "QEMU завершился с ошибкой \(status).\n\(log.suffix(600))"
        }
    }

    /// Установщик ждёт «Press any key to boot from CD»: нажимаем пробел за пользователя, пока не начнётся загрузка.
    /// Когда появится это сообщение, зависит от скорости диска. В самом мастере лишние пробелы уже опасны.
    private func pressAnyKey(_ socket: String) {
        Task.detached {
            for _ in 0..<180 {
                try? await Task.sleep(for: .milliseconds(500))
                if let read = try? QMP.bytesRead("cdwin", socket: socket), read > 24 << 20 { return }
                _ = try? QMP.execute("send-key", ["keys": [["type": "qcode", "data": "spc"]]], socket: socket)
            }
        }
    }

    private func send(_ command: String, _ vm: VMConfig, then state: RunState? = nil) {
        let socket = paths(vm).socket.path
        Task {
            do {
                try await Task.detached { _ = try QMP.execute(command, socket: socket) }.value
                if let state, processes[vm.id] != nil { states[vm.id] = state }
            } catch { self.error = error.localizedDescription }
        }
    }

    func pause(_ vm: VMConfig) { send("stop", vm, then: .paused) }
    func resume(_ vm: VMConfig) { send("cont", vm, then: .running) }
    /// Windows на паузе не услышит кнопку питания, поэтому сначала будим.
    /// Завершает Windows и сразу запускает её с новыми настройками машины.
    private func restart(_ vm: VMConfig) {
        restarting.insert(vm.id)
        Task {
            try? await Task.sleep(for: .seconds(5))   // установка драйверов дописывает журнал
            shutdown(vm)
        }
    }
    func shutdown(_ vm: VMConfig) {
        guard state(vm) == .paused else { send("system_powerdown", vm); return }
        let socket = paths(vm).socket.path
        states[vm.id] = .running
        Task {
            do { try await Task.detached { try QMP.execute("cont", socket: socket); try QMP.execute("system_powerdown", socket: socket) }.value }
            catch { self.error = error.localizedDescription }
        }
    }
    func forceOff(_ vm: VMConfig) { send("quit", vm) }

    private func windowClosed(_ id: UUID) {
        guard let vm = vms.first(where: { $0.id == id }) else { return }
        unlocked.remove(id)
        switch vm.onClose {
        case .keep: break
        case .pause: if state(vm) == .running { pause(vm) }
        case .shutdown: shutdown(vm)
        }
    }

    /// Показывает экран; машину на паузе перед этим будим.
    func open(_ vm: VMConfig) {
        if state(vm) == .off { start(vm); return }
        Task {
            guard await allowed(vm) else { return }
            if state(vm) == .paused { resume(vm) }
            sessions[vm.id]?.show()
        }
    }

    func startAutomatic() { vms.filter(\.startsWithApp).forEach { start($0) } }

    /// Windows, которой давно не пользуются, сама встаёт на паузу.
    private func pauseIdle() {
        for vm in vms where state(vm) == .running && !vm.installing && !snapshotting.contains(vm.id) {
            guard let session = sessions[vm.id], session.canSleep else { continue }
            session.asleep = true
            pause(vm)
        }
    }
    /// Будит только ту Windows, что уснула сама: паузу, поставленную вручную, движение мыши не снимает.
    private func wake(_ id: UUID) {
        guard let vm = vms.first(where: { $0.id == id }) else { return }
        sessions[id]?.asleep = false
        resume(vm)
    }
    private func statesChanged() {
        for (id, state) in states where state == .running { sessions[id]?.asleep = false; sessions[id]?.syncClock() }
        // Пока Windows работает, Mac не засыпает сам; на паузе ему ничего не мешает.
        let running = states.values.contains(.running)
        if running, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Работает Windows")
        } else if !running, let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }

    /// Копия APFS: место занимают только различия.
    func clone(_ vm: VMConfig) async {
        guard state(vm) == .off else { return }
        var copy = vm
        copy.id = UUID()
        copy.name = vm.name + " — копия"
        copy.pinned = []   // значки остаются у исходной машины
        let from = paths(vm), to = paths(copy)
        let done: Void? = await background("Копирую машину…") {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: to.folder, withIntermediateDirectories: true)
                try fm.copyItem(at: from.disk, to: to.disk)
                try fm.copyItem(at: from.vars, to: to.vars)
            } catch { try? fm.removeItem(at: to.folder); throw error }
        }
        if done != nil { save(copy) }
    }

    func importMachine(_ url: URL) async -> UUID? {
        guard let qemu else { return nil }
        var vm = VMConfig(name: url.deletingPathExtension().lastPathComponent, cpus: 4, memoryGB: 6, diskGB: 64, windowsISO: nil, driversISO: nil)
        Host.apply(.performance, to: &vm)
        suggestImages(for: &vm)
        vm.windowsISO = nil
        vm.installing = false
        vm.retina = true
        let paths = paths(vm), draft = vm
        let ready: VMConfig? = await background("Импортирую диск, это займёт несколько минут…") {
            var vm = draft
            do { try qemu.importDisk(url, for: &vm, paths: paths) }
            catch { try? FileManager.default.removeItem(at: paths.folder); throw error }
            return vm
        }
        guard let ready else { return nil }
        save(ready)
        return ready.id
    }

    func grow(_ vm: VMConfig, to size: Int) async {
        guard let qemu, state(vm) == .off, size > vm.diskGB else { return }
        let paths = paths(vm)
        let done: Void? = await background("Увеличиваю диск…") { try qemu.growDisk(to: size, paths: paths) }
        if done != nil { var new = vm; new.diskGB = size; save(new) }
    }

    /// Сколько файлы машины занимают на Mac.
    func diskUsage(_ vm: VMConfig) -> Int64 {
        let values = try? paths(vm).disk.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? 0)
    }

    func screenshot(_ vm: VMConfig) {
        guard !isLocked(vm), let image = sessions[vm.id]?.screenshot() else { return }
        ToolBox.save(image, name: "Windows")
    }

    func delete(_ vm: VMConfig) {
        do {
            try FileManager.default.trashItem(at: paths(vm).folder, resultingItemURL: nil)
            vms.removeAll { $0.id == vm.id }
        } catch { self.error = error.localizedDescription }
    }

    func loadSnapshots(_ vm: VMConfig) async {
        guard let qemu else { return }
        // Диск работающей машины заблокирован: о снимках спрашиваем её саму.
        let paths = paths(vm), off = state(vm) == .off
        if let list = try? await Task.detached(operation: { try off ? qemu.snapshots(paths: paths) : LiveSnapshots.list(socket: paths.socket.path) }).value {
            snapshots[vm.id] = list
        }
    }

    func snapshot(_ action: String, _ name: String, _ vm: VMConfig) async {
        let off = state(vm) == .off
        guard let qemu, off || action != "-a" else { return }
        if temporary.contains(vm.id), !off { error = "Windows запущена без сохранения изменений, снимок не сохранится."; return }
        let paths = paths(vm)
        await background("Работаю со снимком…") {
            if off { try qemu.snapshot(action, name, paths: paths) }
            else if action == "-c" { try LiveSnapshots.create(name, socket: paths.socket.path) }
            else { try LiveSnapshots.delete(name, socket: paths.socket.path) }
        }
        await loadSnapshots(vm)
    }
}
