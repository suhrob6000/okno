import AppKit
import CryptoKit
import OknoCore

/// Резервные копии машин: расписание, ход работы, восстановление.
@MainActor
final class Backups: ObservableObject {
    struct Job { let vm: UUID, title: String, stop: Stop; var share = 0.0 }
    @Published private(set) var job: Job?
    @Published private(set) var copies: [UUID: [BackupCopy]] = [:]
    /// Последняя неудача: показывается рядом с настройкой, а не окном посреди работы.
    @Published private(set) var problems: [UUID: String] = [:]
    private unowned let store: Store
    private var tried: [UUID: Date] = [:]

    init(_ store: Store) { self.store = store }

    func reload(_ vm: VMConfig) {
        guard let plan = vm.backup else { copies[vm.id] = nil; return }
        Task { copies[vm.id] = await Task.detached { Backup.list(vm, in: URL(fileURLWithPath: plan.folder)) }.value }
    }

    /// Копии, которым пора. Если диск не подключён, ждём молча: о сроке напомнит главное окно.
    func runDue() {
        guard job == nil else { return }
        for vm in store.vms where !vm.installing && vm.download == nil {
            guard let plan = vm.backup, plan.days > 0, Backup.isAvailable(plan), !store.isTemporary(vm),
                  tried[vm.id].map({ Date().timeIntervalSince($0) > 6 * 3600 }) ?? true else { continue }
            Task {
                let all = await Task.detached { Backup.list(vm, in: URL(fileURLWithPath: plan.folder)) }.value
                copies[vm.id] = all
                if Backup.isDue(plan, last: all.first?.date) { create(vm, quietly: true) }
            }
        }
    }

    func create(_ vm: VMConfig, quietly: Bool = false) {
        guard job == nil, let plan = vm.backup, let qemu = store.qemu else { return }
        guard !store.isTemporary(vm) else { problems[vm.id] = String(localized: "Windows запущена без сохранения изменений. Копию можно сделать после обычного запуска."); return }
        tried[vm.id] = Date()
        problems[vm.id] = nil
        let stop = Stop(), paths = store.paths(vm), socket = store.state(vm) == .running ? paths.socket.path : nil
        begin(vm, String(localized: "Резервная копия «\(vm.name)»"), stop, prepare: { [store] in await store.sessions[vm.id]?.flush() }) { report in
            _ = try Backup.create(vm, paths: paths, qemu: qemu, plan: plan, socket: socket, stop: stop, progress: report)
        } done: { [self] error in
            if let error {
                problems[vm.id] = error.localizedDescription
                if quietly { Toasts.shared.show(app: vm.name, texts: [String(localized: "Резервная копия не сделана"), error.localizedDescription], vm: vm.id) }
            }
            else if !stop.stopped { store.change(vm) { $0.lastBackup = Date() } }
            reload(vm)
        }
    }

    func restore(_ copy: BackupCopy, of vm: VMConfig) {
        guard job == nil, let qemu = store.qemu else { return }
        let stop = Stop(), root = store.root, name = String(localized: "\(vm.name) из копии \(copy.date.formatted(date: .numeric, time: .omitted))")
        begin(vm, String(localized: "Восстанавливаю «\(vm.name)»"), stop) { report in
            _ = try Backup.restore(copy, name: name, root: root, qemu: qemu, stop: stop, progress: report)
        } done: { [self] error in
            if let error { store.error = error.localizedDescription } else { store.load() }
        }
    }
    /// Копия, сделанная на другом Mac или до переустановки: папку показывает человек.
    func restore(from url: URL) {
        guard let copy = Backup.copy(at: url), let data = try? Data(contentsOf: url.appendingPathComponent("config.json")),
              let vm = try? JSONDecoder().decode(VMConfig.self, from: data) else {
            store.error = String(localized: "Это не копия Okno. Выберите папку с датой в названии и расширением oknobackup.")
            return
        }
        restore(copy, of: vm)
    }

    private func begin(_ vm: VMConfig, _ title: String, _ stop: Stop, prepare: @escaping @MainActor () async -> Void = {}, _ work: @escaping @Sendable (@escaping @Sendable (Double) -> Void) throws -> Void, done: @escaping (Error?) -> Void) {
        job = Job(vm: vm.id, title: title, stop: stop)
        let awake = ProcessInfo.processInfo.beginActivity(options: [.background, .idleSystemSleepDisabled], reason: "Okno: backup")
        let report: @Sendable (Double) -> Void = { [weak self] share in Task { @MainActor in self?.job?.share = share } }
        Task {
            var failure: Error?
            await prepare()
            do { try await Task.detached(priority: .utility) { try work(report) }.value }
            catch is CancellationError {} catch { failure = error }
            ProcessInfo.processInfo.endActivity(awake)
            job = nil
            done(failure)
            finished.forEach { $0() }
            finished = []
        }
    }
    func cancel() { job?.stop.stop() }
    private var finished: [() -> Void] = []
    /// Перед выходом из Okno незаконченную копию надо остановить и убрать за собой.
    func cancel(then work: @escaping () -> Void) {
        guard job != nil else { work(); return }
        finished.append(work)
        cancel()
    }

    /// Строка для главного окна: когда была копия и не пора ли подключить диск.
    func status(_ vm: VMConfig) -> (text: String, late: Bool)? {
        guard let plan = vm.backup else { return nil }
        if problems[vm.id] != nil { return (String(localized: "Резервная копия не сделана"), true) }
        let last = copies[vm.id]?.first?.date ?? vm.lastBackup
        guard let last else { return (Backup.isAvailable(plan) ? String(localized: "Резервных копий ещё нет") : String(localized: "Подключите диск для резервной копии"), true) }
        let late = plan.days > 0 && Date().timeIntervalSince(last) > Double(plan.days) * 86400 * 1.5
        let when = last.formatted(.relative(presentation: .named))
        return (late && !Backup.isAvailable(plan) ? String(localized: "Копия: \(when). Подключите диск, чтобы сделать новую") : String(localized: "Резервная копия: \(when)"), late)
    }
}

/// Программы Windows, которые видны и пока она выключена: названия и значки с прошлого раза.
@MainActor
final class ProgramCache {
    private let folder: URL
    private(set) var apps: [GuestApp] = []
    private(set) var icons: [String: NSImage] = [:]
    private var saved: [String: Data] = [:]

    init(_ folder: URL) {
        self.folder = folder
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("list.json")), let list = try? JSONDecoder().decode([[String]].self, from: data) else { return }
        apps = list.filter { $0.count == 2 }.map { GuestApp(name: $0[0], path: $0[1]) }
    }
    private func file(_ path: String) -> URL { folder.appendingPathComponent(Data(path.utf8).sha + ".png") }
    func icon(_ path: String) -> NSImage? {
        if let known = icons[path] { return known }
        guard let image = NSImage(contentsOf: file(path)) else { return nil }
        icons[path] = image
        return image
    }
    func save(_ new: [GuestApp]) {
        guard !new.isEmpty, new != apps else { return }
        apps = new
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(new.map { [$0.name, $0.path] }).write(to: folder.appendingPathComponent("list.json"), options: .atomic)
    }
    func save(icon data: Data, _ path: String) {
        icons[path] = NSImage(data: data)
        guard saved.updateValue(data, forKey: path) != data else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(path), options: .atomic)
    }
}

private extension Data {
    var sha: String { SHA256.hash(data: self).prefix(12).map { String(format: "%02x", $0) }.joined() }
}
