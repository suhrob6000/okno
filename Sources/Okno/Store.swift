import AppKit
import OknoCore

enum RunState { case off, running, paused }

@MainActor
final class Store: ObservableObject {
    @Published var vms: [VMConfig] = []
    @Published var states: [UUID: RunState] = [:] { didSet { if states != oldValue { statesChanged() } } }
    @Published var snapshots: [UUID: [Snapshot]] = [:]
    @Published var qemu = QEMU.locate()
    @Published var error: String? { didSet { if let error { errors = (errors + ["\(Date().formatted(.iso8601)) \(error)"]).suffix(50) } } }
    /// Последние ошибки для отчёта; наружу уходят только очищенными.
    private(set) var errors: [String] = []
    @Published var busy: String?

    @Published private(set) var sessions: [UUID: Session] = [:]
    private var processes: [UUID: Process] = [:]
    private let server = AgentServer()
    private var activity: NSObjectProtocol?
    let root: URL
    lazy var backups = Backups(self)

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
            MainActor.assumeIsolated { self?.error = String(localized: "Связь с агентом Windows не работает: \(text)") }
        }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pauseIdle() } }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkGraphics() } }
        Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.snapshotDaily(); self?.backups.runDue() } }
        let disks = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            disks.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.sessions.values.forEach { $0.refreshVolumes() } } }
        }
        // Подключили диск с копиями: вдруг копию давно пора сделать.
        disks.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self?.vms.forEach { self?.backups.reload($0) }; self?.backups.runDue() } }
        }
        disks.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.sessions.values.forEach { $0.refreshVolumes(without: url) } }
        }
        disks.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { debugLog("mac woke"); self?.sessions.values.forEach { $0.macWoke() } }
        }
        Toasts.shared.start()
        memory.start(self)
        Toasts.shared.relief = { [weak self] id, off in
            guard let self, let vm = vms.first(where: { $0.id == id }), state(vm) == .running else { return }
            off ? shutdown(vm) : pause(vm)
        }
        Toasts.shared.opened = { [weak self] id in if let vm = self?.vms.first(where: { $0.id == id }) { self?.open(vm) } }
        do { try server.start() } catch { self.error = String(localized: "Связь с агентом Windows не работает: \(error.localizedDescription)") }
    }

    private func vm(_ token: String?) -> VMConfig? { { let same = vms.filter { $0.token == token }; return same.first { sessions[$0.id] != nil } ?? same.first }() }

    private func received(_ link: AgentServer.Link, _ message: [String: Any]) {
        guard var vm = vm(link.token), let session = sessions[vm.id] else { return }
        if message["t"] as? String == "hello" {
            // Агент запускается после установки, значит, образ Windows больше не нужен.
            if vm.installing {
                vm.installing = false
                if message["gpu"] as? Bool == true { vm.display = .virtio }
                let secret = SetupPassword.exists(paths(vm))
                SetupPassword.remove(paths(vm))
                save(vm)
                // Новый драйвер экрана работает только с другой видеокартой, а диск с паролем нужно собрать заново,
                // поэтому Windows запускается ещё раз. Пока она выключена, снимаем чистую систему.
                if vm.display == .virtio || secret { clean.insert(vm.id); restart(vm) }
            } else if restarting.contains(vm.id) { restart(vm) }   // Windows успела перезагрузиться сама и запрос пропустила
            debugLog("agent \(message["times"] ?? "")")
            session.attach(link, version: message["version"] as? String ?? "", build: message["system"] as? String ?? "")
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

    // MARK: Программы на главном окне

    private var programs: [UUID: ProgramCache] = [:]
    func cache(_ vm: VMConfig) -> ProgramCache {
        if let known = programs[vm.id] { return known }
        let new = ProgramCache(paths(vm).programs)
        programs[vm.id] = new
        return new
    }
    func apps(_ vm: VMConfig) -> [GuestApp] { sessions[vm.id].map { $0.apps.isEmpty ? cache(vm).apps : $0.apps } ?? cache(vm).apps }
    func icon(_ app: GuestApp, _ vm: VMConfig) -> NSImage? { sessions[vm.id]?.icons[app.path] ?? cache(vm).icon(app.path) }
    /// Закреплённые, потом программы со значками на Mac, потом недавние.
    func home(_ vm: VMConfig, _ count: Int) -> [GuestApp] {
        var seen = Set<String>()
        let known = apps(vm), programs = known.filter { !$0.isExtra }
        let chosen = ((vm.favorites ?? []) + vm.pinned + vm.recent).map { GuestApp.known($0, in: known) } + programs.filter { !$0.isSystem } + programs.filter(\.isSystem)
        return Array(chosen.filter { seen.insert($0.path.lowercased()).inserted }.prefix(count))
    }
    func isFavorite(_ app: GuestApp, _ vm: VMConfig) -> Bool { vm.favorites?.contains { $0.path == app.path } ?? false }
    func toggleFavorite(_ app: GuestApp, _ vm: VMConfig) { change(vm) { $0.favorites = Self.toggled($0.favorites, app) } }
    func toggleStart(_ app: GuestApp, _ vm: VMConfig) { change(vm) { $0.startApps = Self.toggled($0.startApps, app) } }
    private static func toggled(_ list: [Launcher]?, _ app: GuestApp) -> [Launcher] {
        let all = list ?? []
        return all.contains { $0.path == app.path } ? all.filter { $0.path != app.path } : all + [Launcher(name: app.name, path: app.path)]
    }
    func change(_ vm: VMConfig, _ work: (inout VMConfig) -> Void) {
        guard var new = vms.first(where: { $0.id == vm.id }) else { return }
        work(&new)
        save(new)
    }
    func isTemporary(_ vm: VMConfig) -> Bool { temporary.contains(vm.id) && state(vm) != .off }

    func paths(_ vm: VMConfig) -> VMPaths { VMPaths(root: root, id: vm.id) }
    func state(_ vm: VMConfig) -> RunState { states[vm.id] ?? .off }
    var hasRunning: Bool { !processes.isEmpty }
    /// Идёт работа с файлами машины, которую нельзя оборвать выходом.
    var isBusy: Bool { busy != nil || !starting.isEmpty }
    /// Загрузка продолжится при следующем запуске, а программы сборки образа надо остановить сейчас.
    func cancelLoading() {
        guard let old = loading else { return }
        old.stop.stop(); old.task.cancel()
        ending = old.task
        loading = nil
    }

    func load() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        vms = folders.compactMap {
            guard let data = try? Data(contentsOf: $0.appendingPathComponent("config.json")) else { return nil }
            return (try? JSONDecoder().decode(VMConfig.self, from: data)).map(Host.honest)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(_ vm: VMConfig) {
        do {
            try JSONEncoder().encode(vm).write(to: paths(vm).config, options: .atomic)
            if !vm.installing { SetupPassword.remove(paths(vm)) }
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

    /// password — только для установки Windows: в настройки машины он не попадает.
    func create(_ vm: VMConfig, password: String = "") async -> Bool {
        guard let qemu, vm.windowsISO != nil || vm.download != nil else { return false }
        let iso = vm.windowsISO
        let paths = paths(vm)
        let done: Void? = await background(String(localized: "Создаю машину…")) {
            if let iso, try !ISOCheck.isARM64(iso) { throw OknoError("Это образ не для ARM64. На Apple Silicon нужна система для ARM64.") }
            do {
                if vm.isWindows, vm.account?.isEmpty == false { try SetupPassword.save(password, paths: paths) }
                try qemu.createFiles(for: vm, paths: paths)
            }
            catch { try? FileManager.default.removeItem(at: paths.folder); throw error }
        }
        guard done != nil else { return false }
        save(vm)
        if vm.download != nil { download(vm) }
        return true
    }

    // MARK: Загрузка систем

    struct Download { var text: String, done: Int64 = 0, total: Int64 = 0, rate = 0.0, error: String? = nil }
    @Published private(set) var downloads: [UUID: Download] = [:]
    private var loading: (id: UUID, stop: Stop, task: Task<Void, Never>)?
    private var ending: Task<Void, Never>?
    private var imagesFolder: URL { root.appendingPathComponent("Images") }

    /// Качает официальный образ, а потом сама начинает установку. Обрыв и перезапуск Okno загрузку не сбрасывают.
    func download(_ vm: VMConfig) {
        guard var vm = vms.first(where: { $0.id == vm.id }), let language = vm.download, loading?.id != vm.id else { return }
        if vm.downloadStopped == true { vm.downloadStopped = nil; save(vm) }
        guard loading == nil else {
            downloads[vm.id] = Download(text: String(localized: "Начнётся, когда закончится другая загрузка"))
            return
        }
        downloads[vm.id] = Download(text: String(localized: "Ищу свежий образ…"))
        let id = vm.id, system = vm.system, folder = imagesFolder
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Okno: system download")
        let meter = Meter()
        let show: @Sendable (Int64, Int64) -> Void = { [weak self] done, total in
            guard let rate = meter.step(done) else { return }
            Task { @MainActor in if self?.loading?.id == id { self?.downloads[id] = Download(text: String(localized: "Скачиваю \(system.name)"), done: done, total: total, rate: rate) } }
        }
        let step: @Sendable (String) -> Void = { [weak self] text in Task { @MainActor in if self?.loading?.id == id { self?.downloads[id] = Download(text: text) } } }
        let stop = Stop(), previous = ending
        loading = (id, stop, Task { [weak self] in
            defer { ProcessInfo.processInfo.endActivity(awake) }
            await previous?.value   // прежняя загрузка могла ещё не отпустить файлы
            do {
                try Task.checkCancellation()
                let iso = try await Self.image(system, language: language, folder: folder, stop: stop, progress: show, step: step)
                try Task.checkCancellation()
                guard let self else { return }
                loading = nil
                downloads[id] = nil
                guard var new = vms.first(where: { $0.id == id }) else { return }
                new.windowsISO = iso.path
                new.download = nil
                save(new)
                start(new)
                nextDownload()
            } catch {
                guard let self, loading?.id == id, !Task.isCancelled else { return }
                loading = nil
                downloads[id] = Download(text: "", error: error.localizedDescription)
                nextDownload()
            }
        })
    }
    private func nextDownload() {
        if loading == nil, let vm = vms.first(where: { $0.download != nil && $0.downloadStopped != true && downloads[$0.id]?.error == nil }) { download(vm) }
    }
    func downloadTitle(_ vm: VMConfig) -> String? {
        guard vm.download != nil else { return nil }
        guard let d = downloads[vm.id], d.error == nil else { return String(localized: "Загрузка остановлена") }
        return d.total > 0 ? String(localized: "Скачивание: \(Int(d.done * 100 / d.total))%") : String(localized: "Подготовка")
    }
    /// Скачанные образы, которые сейчас не нужны ни одной установке.
    func removeImages() {
        let fm = FileManager.default
        let used = Set(vms.filter { $0.installing || state($0) != .off }.compactMap(\.windowsISO))
        let active = loading != nil || vms.contains { $0.download != nil }
        let files = ((try? fm.contentsOfDirectory(at: imagesFolder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? [])
            .filter { ImageCatalog.isDownloaded($0.lastPathComponent) && !used.contains($0.path) && !(active && $0.pathExtension != "iso") }
        let size = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
        let alert = NSAlert()
        guard !files.isEmpty else {
            alert.messageText = String(localized: "Лишних образов нет")
            alert.runModal()
            return
        }
        alert.messageText = String(localized: "Удалить скачанные образы?")
        alert.informativeText = String(localized: "Освободится \(size.formatted(.byteCount(style: .file))). Установленным системам образы не нужны, а для новой установки Okno скачает их заново.")
            + "\n\n" + files.map(\.lastPathComponent).joined(separator: "\n")
        alert.addButton(withTitle: String(localized: "Удалить"))
        alert.addButton(withTitle: String(localized: "Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            for file in files { try fm.removeItem(at: file) }
            for var vm in vms where vm.windowsISO.map({ path in files.contains { $0.path == path } }) == true { vm.windowsISO = nil; save(vm) }
        } catch { self.error = error.localizedDescription }
    }
    func stopDownload(_ vm: VMConfig) {
        downloads[vm.id] = nil
        if var new = vms.first(where: { $0.id == vm.id }), new.download != nil { new.downloadStopped = true; save(new) }
        if loading?.id == vm.id { cancelLoading(); nextDownload() }
    }

    private nonisolated static func image(_ system: GuestSystem, language: String, folder: URL, stop: Stop, progress: @escaping @Sendable (Int64, Int64) -> Void,
                                          step: @escaping @Sendable (String) -> Void) async throws -> URL {
        let source: SystemImage
        switch system {
        case .windows: source = try await ImageCatalog.windows(language: language)
        case .ubuntu: source = try await ImageCatalog.ubuntu()
        case .debian: source = try await ImageCatalog.debian()
        case .other: throw OknoError("Для этой системы нужен свой образ")
        }
        guard system.isWindows else { return try await Downloader.fetch(source, to: folder, progress: progress) }
        let iso = folder.appendingPathComponent((source.file as NSString).deletingPathExtension + ".iso")
        if FileManager.default.fileExists(atPath: iso.path) { return iso }
        let esd = try await Downloader.fetch(source, to: folder, reserve: WindowsImage.space, progress: progress)
        try await withTaskCancellationHandler { try await Task.detached { try WindowsImage.build(esd: esd, to: iso, stop: stop, step: step) }.value } onCancel: { stop.stop() }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: esd)
        return iso
    }

    /// Драйвер Windows узнаёт размер монитора только при запуске машины.
    private static func guestScreen(_ vm: VMConfig) -> (width: Int, height: Int)? {
        guard let screen = NSScreen.main else { return nil }
        let k = vm.retina ? screen.backingScaleFactor : 1
        // Linux меняет размер позже, когда проснётся агент SPICE, а до него должен подходить к новому окну.
        guard vm.isWindows else { return (Int(1280 * k), Int(800 * k)) }
        let w = Int(screen.frame.width * k) / 8 * 8, h = Int(screen.frame.height * k) / 2 * 2
        return w >= 640 && h >= 400 ? (w, h) : nil
    }

    /// discard: всё, что изменится за этот сеанс, пропадёт после выключения.
    func start(_ vm: VMConfig, discard: Bool = false, mode: ViewMode? = nil, then ready: ((Session) -> Void)? = nil) {
        guard qemu != nil, vm.download == nil, processes[vm.id] == nil, starting.insert(vm.id).inserted else { return }
        Task {
            defer { starting.remove(vm.id) }
            guard await allowed(vm) else { return }
            var bridge = false
            if vm.bridged, !vm.installing {
                let socket = paths(vm).network.path
                do { try await Task.detached { try Bridge.open(socket: socket) }.value; bridge = true }
                catch { self.error = String(localized: "Windows запущена без отдельного адреса в сети. \(error.localizedDescription)") }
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
        guard await Owner.confirm(String(localized: "открыть «\(vm.name)»")) else { return false }
        unlocked.insert(vm.id)
        return true
    }
    func setProtection(_ on: Bool, _ vm: VMConfig) {
        Task {
            guard await Owner.confirm(on ? String(localized: "защитить «\(vm.name)»") : String(localized: "снять защиту с «\(vm.name)»")),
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
            if address.host == "state", text == "on", let vm = vms.first { start(vm) }
            if address.host == "state", text == "quit" { quitWhenOff() }
            if address.host == "state", text == "wake" { sessions.values.forEach { $0.macWoke() } }
            if address.host == "key", let action = HotAction(rawValue: text) { perform(action) }
            if address.host == "backup", let vm = vms.first {
                if text == "restore", let copy = backups.copies[vm.id]?.first { backups.restore(copy, of: vm) }
                else { change(vm) { $0.backup = BackupPlan(folder: text) }; if let new = vms.first(where: { $0.id == vm.id }) { backups.create(new) } }
            }
            if address.host == "center" { ControlCenter.debugWindow(self, text) }
            if address.host == "create" { ControlCenter.debugWindow(CreateView { _ in }.environmentObject(self), text) }
            if address.host == "settings" { NotificationCenter.default.post(name: .debugSettings, object: text) }
            if address.host == "shot", let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), let view = window.contentView?.superview,
               let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: text))
            }
            for (id, session) in sessions {
                if address.host == "agent", let m = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { session.ask(m) }
                if address.host == "mode", let mode = ViewMode(rawValue: text) { session.setMode(mode) }
                if address.host == "window" { session.debug(text) }
                if address.host == "state", let vm = vms.first(where: { $0.id == id }) { ["off": shutdown, "pause": pause, "resume": resume][text]?(vm) }
                if address.host == "pressure" { memory.changed(text == "on") }
                if address.host == "report" { Task { try? Diagnostics.zip(await report(), to: URL(fileURLWithPath: text)) } }
                if address.host == "pin", let vm = vms.first(where: { $0.id == id }), let app = session.apps.first(where: { $0.name == text }) { Task { await pin(app, vm, dock: false) } }
            }
            return
        }
        if address.host == "start" || address.host == "program" {
            // Только показ и запуск того, что Windows сама прислала в списке программ.
            guard let id = UUID(uuidString: address.deletingLastPathComponent().lastPathComponent), let session = sessions[id],
                  let vm = vms.first(where: { $0.id == id }), !isLocked(vm) else { return }
            if state(vm) == .paused { resume(vm) }
            if address.host == "program" { session.program(address.lastPathComponent) } else { session.start(address.lastPathComponent) }
            return
        }
        guard address.host == "launch", let id = UUID(uuidString: address.lastPathComponent) else { return }
        guard let vm = vms.first(where: { $0.pinned.contains { $0.id == id } }), let launcher = vm.pinned.first(where: { $0.id == id }) else {
            error = String(localized: "Эта программа больше не связана с Okno. Удалите её значок и создайте новый.")
            return
        }
        run(vm, mode: .coherence) { $0.launch(path: launcher.path) }
    }
    /// Открывает файлы Mac в Windows; если машин несколько, выбирает работающую.
    func open(files: [URL]) {
        let ready = vms.filter { $0.isWindows && !$0.installing }
        guard let vm = ready.first(where: { state($0) != .off }) ?? ready.first else { error = String(localized: "Нет машины с установленной Windows."); return }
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
    func launch(_ app: GuestApp, _ vm: VMConfig, remember: Bool = true) {
        if remember, var new = vms.first(where: { $0.id == vm.id }), new.recent.first?.path != app.path {
            let old = new.recent.first { $0.path == app.path }
            new.recent = Array(([old ?? Launcher(name: app.name, path: app.path)] + new.recent.filter { $0.path != app.path }).prefix(6))
            save(new)
        }
        run(vm) { $0.launch(path: app.path) }
    }
    /// Запущены с меньшей памятью, чем настроено: по такому сеансу о нужной памяти не судим.
    private var lean: Set<UUID> = []
    /// Автоматический профиль: ресурсы следующего запуска по нагрузке этого.
    private func learn(_ vm: VMConfig) {
        guard !lean.contains(vm.id), let load = sessions[vm.id]?.load, var new = vms.first(where: { $0.id == vm.id }), new.profile == .auto, !vm.installing else { return }
        let next = load.next(cpus: new.cpus, memoryGB: new.memoryGB, host: Host.resources)
        guard next != (new.cpus, new.memoryGB) else { return }
        (new.cpus, new.memoryGB) = next
        save(new)
    }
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
        let socket = paths(vm).socket.path, keep = vm.dailySnapshots, folder = paths(vm).folder, session = sessions[vm.id]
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
                        await session?.flush()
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

    private func launch(_ config: VMConfig, discard: Bool, mode: ViewMode?, bridge: Bool) {
        var vm = config
        if !vm.isWindows {
            let lost = LinuxTools.unavailable(vm.shares)
            if !lost.isEmpty {
                vm.shares.removeAll(where: lost.contains)
                error = String(localized: "Папки недоступны и пока не подключены: \(lost.map(\.name).joined(separator: ", ")). Проверьте, что они на месте и что macOS разрешает Okno их открывать.")
            }
        }
        let paths = paths(vm)
        guard let qemu, processes[vm.id] == nil else { return }
        // У копии тот же ключ агента, что у оригинала.
        if let twin = vms.first(where: { $0.id != vm.id && $0.token == vm.token && processes[$0.id] != nil }) {
            error = String(localized: "Сначала завершите работу «\(twin.name)»: это копия той же машины.")
            return
        }
        for iso in [vm.installing ? vm.windowsISO : nil, vm.driversISO].compactMap({ $0 })
        where !FileManager.default.fileExists(atPath: iso) {
            error = String(localized: "Не найден образ: \(iso)")
            return
        }
        try? FileManager.default.removeItem(at: paths.socket)
        try? FileManager.default.removeItem(at: paths.display)
        FileManager.default.createFile(atPath: paths.log.path, contents: nil)
        var server: SharedFolderServer?
        let engine = vm.accelerated && (!vm.installing || !vm.isWindows) ? Engine3D.bundled : nil
        do {
            try AnswerFile.refresh(for: vm, paths: paths, gpu: engine?.driver, graphics: vm.vulkan ? engine?.graphics : nil)
            if vm.isWindows, !vm.shares.isEmpty, SharedFolderServer.isAvailable {
                server = try SharedFolderServer(folders: vm.shares, folder: paths.shares)
            }
        } catch { self.error = String(localized: "Общие папки не подключены: \(error.localizedDescription)") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: engine?.launcher ?? qemu.system)
        // Автоматический профиль смотрит и на то, сколько памяти у Mac свободно сейчас.
        var now = vm
        if vm.profile == .auto, !vm.installing { now.memoryGB = Host.resources.fit(vm.memoryGB, freePercent: Host.freeMemoryPercent) }
        if now.memoryGB < vm.memoryGB { lean.insert(vm.id); debugLog("память \(now.memoryGB) из \(vm.memoryGB) ГБ") } else { lean.remove(vm.id) }
        process.arguments = qemu.arguments(for: now, paths: paths, shares: server?.command, screen: Self.guestScreen(vm),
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
            started[vm.id] = Date()
            sessions[vm.id] = try Session(vm: vm, socket: paths.display.path, shares: server, is3D: engine != nil, mode: mode) { [weak self] in self?.error = $0 }
            sessions[vm.id]?.diskVersion = vm.isWindows ? AnswerFile.version(on: paths) : ""
            let id = vm.id
            sessions[id]?.agentSocket = paths.guestAgent.path
            if vm.isWindows { sessions[id]?.cache = cache(vm) }
            // Кнопки и подписи главного окна зависят от связи с Windows, а сеанс они не наблюдают.
            sessions[id]?.linked = { [weak self] in self?.objectWillChange.send() }
            sessions[id]?.closed = { [weak self] in self?.windowClosed(id) }
            sessions[id]?.wake = { [weak self] in self?.wake(id) }
            sessions[id]?.screenChosen = { [weak self] size, scale, coherence in
                guard let self, var new = self.vms.first(where: { $0.id == id }) else { return }
                if let size { new.screenSize = size }
                if coherence { new.coherenceScale = scale } else { new.screenScale = scale }
                self.save(new)
            }
            if vm.installing { if vm.isWindows { pressAnyKey(paths.socket.path) } else { insertTools(paths) } }
            if discard { temporary.insert(vm.id) } else { temporary.remove(vm.id) }
            snapshotDaily(vm)
        } catch { self.error = error.localizedDescription }
    }

    private var renderers: [UUID: RenderServerWatch] = [:]
    /// Процесс, который рисует Windows, погиб: сам экран уже не оживёт, хотя Windows работает.
    private func checkGraphics() {
        for vm in vms {
            guard let process = processes[vm.id], process.isRunning, sessions[vm.id]?.uses3D == true else { renderers[vm.id] = nil; continue }
            guard let loss = renderers[vm.id, default: RenderServerWatch()].check(RenderServerWatch.state(under: process.processIdentifier)) else { continue }
            debugLog("render-server lost: \(loss)")
            switch loss {
            case .desktop: sessions[vm.id]?.restartDesktop()
            case .everything: Task { offerGraphicsRestart(vm) }
            }
        }
    }
    private func offerGraphicsRestart(_ vm: VMConfig) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Экран «\(vm.name)» перестал обновляться")
        alert.informativeText = String(localized: "Остановился процесс, который рисует Windows на видеокарте Mac. Вернуть картинку может только перезапуск машины. Windows получит обычную команду завершения работы, но несохранённые данные в программах могут пропасть.")
        alert.addButton(withTitle: String(localized: "Перезапустить"))
        alert.addButton(withTitle: String(localized: "Не сейчас"))
        // Чужую работу не перебиваем: окно Okno подождёт, а о нём скажет уведомление.
        if !NSApp.isActive { Toasts.shared.show(app: vm.name, texts: [alert.messageText, String(localized: "Откройте Okno, чтобы перезапустить машину.")], vm: vm.id) }
        guard alert.runModal() == .alertFirstButtonReturn, processes[vm.id] != nil else { return }
        restarting.insert(vm.id)
        shutdown(vm)
    }

    private var restarting: Set<UUID> = []
    private var started: [UUID: Date] = [:]
    /// Когда машину последний раз пришлось поднимать после сбоя.
    private var recovered: [UUID: Date] = [:]
    /// Только что установленные: перед вторым запуском с них снимают «Чистую систему».
    private var clean: Set<UUID> = []
    /// Следит за памятью Mac.
    let memory = MemoryGuard()
    private func ended(_ vm: VMConfig, status: Int32) {
        learn(vm)
        let quitting = quitUntil > Date()
        defer {
            if quitting, processes.isEmpty, !isBusy { DispatchQueue.main.async { NSApp.terminate(nil) } }
            let first = clean.remove(vm.id) != nil && status == 0
            if restarting.remove(vm.id) != nil, status == 0, !quitting, let fresh = vms.first(where: { $0.id == vm.id }) {
                Task {
                    if first { await snapshot("-c", String(localized: "Чистая система"), fresh) }
                    start(fresh)
                }
            }
        }
        processes[vm.id] = nil
        states[vm.id] = .off
        unlocked.remove(vm.id)
        sessions.removeValue(forKey: vm.id)?.end()
        let paths = paths(vm)
        if !vm.isWindows, var fresh = vms.first(where: { $0.id == vm.id }), fresh.installing, LinuxTools.isInstalled(vars: paths.vars) {
            fresh.installing = false
            save(fresh)
        }
        try? FileManager.default.removeItem(at: paths.socket)
        SharedFolderServer.clear(paths.shares)   // там пароль этого запуска
        if status != 0 {
            let log = (try? String(contentsOf: paths.log, encoding: .utf8)) ?? ""
            // Новый запуск начнёт журнал заново, а для разбора нужен этот.
            let saved = paths.folder.appendingPathComponent("crash.log")
            try? FileManager.default.removeItem(at: saved)
            try? FileManager.default.copyItem(at: paths.log, to: saved)
            let ran = started[vm.id].map { Date().timeIntervalSince($0) } ?? 0
            if !vm.installing, !quitting, !temporary.contains(vm.id), let fresh = vms.first(where: { $0.id == vm.id }),
               Recovery.shouldRestart(status: status, ran: ran, sinceLast: recovered[vm.id].map { Date().timeIntervalSince($0) }) {
                debugLog("crash \(status), restarting")
                recovered[vm.id] = Date()
                Toasts.shared.show(app: vm.name, texts: [String(localized: "Машина неожиданно остановилась"), String(localized: "Okno запускает её снова. Несохранённые данные в программах могли пропасть.")], vm: vm.id)
                start(fresh)
                return
            }
            error = String(localized: "QEMU завершился с ошибкой \(status).\n\(String(log.suffix(600)))")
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

    /// Установщик Debian спотыкается о второй диск, поэтому диск OKNO появляется, когда система уже установлена.
    private func insertTools(_ paths: VMPaths) {
        guard !LinuxTools.isInstalled(vars: paths.vars) else { return }   // ставят заново поверх старой системы
        Task.detached {
            repeat {
                try? await Task.sleep(for: .seconds(5))
                guard LinuxTools.isInstalled(vars: paths.vars) else { continue }
                do { try LinuxTools.insert(paths.answerISO, socket: paths.socket.path) } catch { debugLog("tools: \(error)") }
                return
            } while FileManager.default.fileExists(atPath: paths.socket.path)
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
    func resume(_ vm: VMConfig) {
        sessions[vm.id]?.resumed()
        send("cont", vm, then: .running)
    }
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
        // Давно не тронутую Windows автопауза усыпила бы посреди выключения.
        sessions[vm.id]?.resumed()
        guard state(vm) == .paused else { send("system_powerdown", vm); return }
        let socket = paths(vm).socket.path
        states[vm.id] = .running
        Task {
            do { try await Task.detached { try QMP.execute("cont", socket: socket); try QMP.execute("system_powerdown", socket: socket) }.value }
            catch { self.error = error.localizedDescription }
        }
    }
    func forceOff(_ vm: VMConfig) { send("quit", vm) }
    /// До какого времени ждём выключения машин, чтобы закрыть Okno. Если Windows держит несохранённый документ, позже не выходим неожиданно.
    private var quitUntil = Date.distantPast
    func quitWhenOff() {
        quitUntil = Date().addingTimeInterval(300)
        for vm in vms where processes[vm.id] != nil { shutdown(vm) }
    }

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

    func startAutomatic() {
        for vm in vms where vm.startsWithApp {
            let apps = vm.startApps ?? []
            // Программы, открытые при входе в Mac, нужны без рабочего стола Windows вокруг.
            start(vm, mode: apps.isEmpty ? nil : .coherence) { session in apps.forEach { session.launch(path: $0.path) } }
        }
        vms.forEach { try? FileManager.default.removeItem(at: paths($0).folder.appendingPathComponent("backup.tmp")); backups.reload($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in self?.backups.runDue() }   // запуску Windows копия мешать не должна
        // Остатки сборки, которую прервал выход из Okno.
        for old in (try? FileManager.default.contentsOfDirectory(at: imagesFolder, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("build-") {
            try? FileManager.default.removeItem(at: old)
        }
        nextDownload()
    }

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
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: String(localized: "Работает Windows"))
        } else if !running, let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }

    /// Копия APFS: место занимают только различия.
    func clone(_ vm: VMConfig) async {
        guard state(vm) == .off else { return }
        var copy = vm
        copy.id = UUID()
        copy.name = vm.name + String(localized: " — копия")
        copy.pinned = []   // значки остаются у исходной машины
        let from = paths(vm), to = paths(copy)
        let done: Void? = await background(String(localized: "Копирую машину…")) {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: to.folder, withIntermediateDirectories: true)
                try fm.copyItem(at: from.disk, to: to.disk)
                try fm.copyItem(at: from.vars, to: to.vars)
                if let password = SetupPassword.read(from) { try SetupPassword.save(password, paths: to) }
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
        let ready: VMConfig? = await background(String(localized: "Импортирую диск, это займёт несколько минут…")) {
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
        let done: Void? = await background(String(localized: "Увеличиваю диск…")) { try qemu.growDisk(to: size, paths: paths) }
        if done != nil { var new = vm; new.diskGB = size; save(new) }
    }

    /// Сколько файлы машины занимают на Mac.
    func diskUsage(_ vm: VMConfig) -> Int64 {
        let values = try? paths(vm).disk.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? 0)
    }

    func screenshot(_ vm: VMConfig) {
        guard !isLocked(vm), let image = sessions[vm.id]?.screenshot() else { return }
        ToolBox.save(image, name: vm.system.name)
    }

    func delete(_ vm: VMConfig) {
        do {
            if SetupPassword.exists(paths(vm)) { SetupPassword.remove(paths(vm)); try? FileManager.default.removeItem(at: paths(vm).answerISO) }
            try FileManager.default.trashItem(at: paths(vm).folder, resultingItemURL: nil)
            vms.removeAll { $0.id == vm.id }
            stopDownload(vm)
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
        if temporary.contains(vm.id), !off { error = String(localized: "Windows запущена без сохранения изменений, снимок не сохранится."); return }
        let paths = paths(vm)
        if !off, action == "-c" { await sessions[vm.id]?.flush() }
        await background(String(localized: "Работаю со снимком…")) {
            if off { try qemu.snapshot(action, name, paths: paths) }
            else if action == "-c" { try LiveSnapshots.create(name, socket: paths.socket.path) }
            else { try LiveSnapshots.delete(name, socket: paths.socket.path) }
        }
        await loadSnapshots(vm)
    }
}

/// Скорость загрузки; отвечает не чаще двух раз в секунду.
private final class Meter: @unchecked Sendable {   // вызывается из одной очереди загрузки
    private var last = Date.distantPast, bytes: Int64 = 0, rate = 0.0
    func step(_ done: Int64) -> Double? {
        let now = Date(), passed = now.timeIntervalSince(last)
        guard passed > 0.5 else { return nil }
        if passed < 60 { let new = Double(done - bytes) / passed; rate = rate == 0 ? new : rate * 0.9 + new * 0.1 }
        last = now; bytes = done
        return rate
    }
}
