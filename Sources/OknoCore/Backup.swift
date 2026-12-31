import Foundation

/// Куда и как часто копировать машину.
public struct BackupPlan: Codable, Hashable, Sendable {
    public var folder: String
    /// Раз в сколько дней; 0 — только вручную.
    public var days = 7
    public var keep = 2
    public init(folder: String) { self.folder = folder }
}

/// Готовая копия машины: папка с диском, памятью прошивки и настройками.
public struct BackupCopy: Identifiable, Hashable, Sendable {
    public var id: String { folder.path }
    public let folder: URL
    public let date: Date
    public let size: Int64
}

/// Полные копии машины на другом диске. Машина может работать: диск копии такой, как после внезапного отключения питания.
public enum Backup {
    public static let suffix = "oknobackup"
    private static let partial = "partial"

    /// Папка копий этой машины. В имени есть её номер, поэтому переименование и тёзки не мешают.
    static func home(_ vm: VMConfig, in folder: URL) -> URL {
        folder.appendingPathComponent("Okno Backups", isDirectory: true).appendingPathComponent(vm.id.uuidString, isDirectory: true)
    }
    static let names: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f
    }()

    public static func isAvailable(_ plan: BackupPlan) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: plan.folder, isDirectory: &folder) && folder.boolValue
    }

    /// Законченные копии, новые первыми. Незаконченная лежит под другим именем.
    public static func list(_ vm: VMConfig, in folder: URL) -> [BackupCopy] {
        let items = (try? FileManager.default.contentsOfDirectory(at: home(vm, in: folder), includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { copy(at: $0) }.sorted { $0.date > $1.date }
    }
    public static func copy(at url: URL) -> BackupCopy? {
        guard url.pathExtension == suffix, let date = names.date(from: url.deletingPathExtension().lastPathComponent),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent("disk.qcow2").path)[.size] as? NSNumber)?.int64Value else { return nil }
        return BackupCopy(folder: url, date: date, size: size)
    }

    public static func isDue(_ plan: BackupPlan, last: Date?, now: Date = .now) -> Bool {
        guard plan.days > 0 else { return false }
        // Небольшой запас, чтобы время копии не уползало каждый раз на полчаса вперёд.
        return last.map { now.timeIntervalSince($0) > Double(plan.days) * 86400 - 3600 } ?? true
    }
    /// Лишние копии удаляются только после удачной новой.
    public static func extra(_ all: [BackupCopy], keep: Int) -> [BackupCopy] { Array(all.sorted { $0.date > $1.date }.dropFirst(max(1, keep))) }

    /// Мгновенный слепок файлов машины на том же диске Mac. socket — если машина сейчас работает.
    static func freeze(_ paths: VMPaths, socket: String?, to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Команда stop дописывает на диск всё, что QEMU держит в памяти. Слепок APFS занимает доли секунды.
        if let socket { try QMP.execute("stop", socket: socket) }
        defer { if let socket { _ = try? QMP.execute("cont", socket: socket) } }
        for file in [paths.disk, paths.vars, paths.config] {
            let target = folder.appendingPathComponent(file.lastPathComponent)
            guard clonefile(file.path, target.path, 0) == 0 else {
                // Обычное копирование держало бы Windows остановленной минутами.
                throw OknoError("Для копии нужен диск Mac в формате APFS: \(String(cString: strerror(errno)))")
            }
        }
    }

    /// progress — доля от 0 до 1.
    public static func create(_ vm: VMConfig, paths: VMPaths, qemu: QEMU, plan: BackupPlan, socket: String?, now: Date = .now,
                              stop: Stop = Stop(), progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> BackupCopy {
        guard isAvailable(plan) else { throw OknoError("Папка для копий недоступна. Подключите диск или выберите другую папку.") }
        let fm = FileManager.default
        let home = home(vm, in: URL(fileURLWithPath: plan.folder))
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        for old in (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? [] where old.pathExtension == partial { try? fm.removeItem(at: old) }

        let frozen = paths.folder.appendingPathComponent("backup.tmp", isDirectory: true)
        try? fm.removeItem(at: frozen)
        defer { try? fm.removeItem(at: frozen) }
        try freeze(paths, socket: socket, to: frozen)

        let disk = frozen.appendingPathComponent("disk.qcow2")
        let need = try measure(disk, qemu)
        if let free = try fm.attributesOfFileSystem(forPath: home.path)[.systemFreeSize] as? NSNumber, free.int64Value < need + 64 << 20 {
            throw OknoError("Для копии нужно \(need.formatted(.byteCount(style: .file))), а на диске свободно \(free.int64Value.formatted(.byteCount(style: .file))).")
        }
        let name = names.string(from: now)
        let draft = home.appendingPathComponent(name + "." + partial, isDirectory: true)
        do {
            try fm.createDirectory(at: draft, withIntermediateDirectories: true)
            let copy = draft.appendingPathComponent("disk.qcow2")
            try convert(disk, to: copy, qemu, stop: stop, progress: progress)
            try Shell.run(qemu.img, ["check", "-q", "-f", "qcow2", copy.path], stop: stop)
            for file in ["efi-vars.fd", "config.json"] { try Data(contentsOf: frozen.appendingPathComponent(file)).write(to: draft.appendingPathComponent(file)) }
            // Внешний диск могут вынуть сразу после сообщения «готово».
            for file in ["disk.qcow2", "efi-vars.fd", "config.json"] {
                let handle = try FileHandle(forUpdating: draft.appendingPathComponent(file))
                if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { fsync(handle.fileDescriptor) }
                try handle.close()
            }
            let ready = home.appendingPathComponent(name + "." + suffix, isDirectory: true)
            try fm.moveItem(at: draft, to: ready)
            guard let done = self.copy(at: ready) else { throw OknoError("Копия не читается") }
            for old in extra(list(vm, in: URL(fileURLWithPath: plan.folder)), keep: plan.keep) { try? fm.removeItem(at: old.folder) }
            return done
        } catch { try? fm.removeItem(at: draft); throw error }
    }

    /// Машина из копии всегда новая: та, что есть сейчас, не меняется.
    public static func restore(_ copy: BackupCopy, name: String, root: URL, qemu: QEMU, stop: Stop = Stop(),
                               progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> VMConfig {
        var vm = try JSONDecoder().decode(VMConfig.self, from: Data(contentsOf: copy.folder.appendingPathComponent("config.json")))
        vm.id = UUID()
        vm.name = name
        vm.pinned = []        // значки остаются у исходной машины
        vm.startsWithApp = false
        vm.backup = nil
        let paths = VMPaths(root: root, id: vm.id), fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.folder, withIntermediateDirectories: true)
            try convert(copy.folder.appendingPathComponent("disk.qcow2"), to: paths.disk, qemu, stop: stop, progress: progress)
            try Data(contentsOf: copy.folder.appendingPathComponent("efi-vars.fd")).write(to: paths.vars)
            try JSONEncoder().encode(vm).write(to: paths.config, options: .atomic)
        } catch { try? fm.removeItem(at: paths.folder); throw error }
        return vm
    }

    private static func measure(_ disk: URL, _ qemu: QEMU) throws -> Int64 {
        struct Size: Decodable { var required: Int64 }
        return try JSONDecoder().decode(Size.self, from: Shell.run(qemu.img, ["measure", "--output=json", "-f", "qcow2", "-O", "qcow2", disk.path])).required
    }
    private static func convert(_ from: URL, to: URL, _ qemu: QEMU, stop: Stop, progress: @escaping @Sendable (Double) -> Void) throws {
        try Shell.run(qemu.img, ["convert", "-p", "-f", "qcow2", "-O", "qcow2", from.path, to.path], stop: stop) { text in
            if let share = Self.share(text) { progress(share) }
        }
    }
    /// qemu-img пишет «    (12.34/100%)» через возврат каретки.
    static func share(_ text: String) -> Double? {
        guard let end = text.range(of: "/100%)", options: .backwards), let start = text.range(of: "(", options: .backwards, range: text.startIndex..<end.lowerBound) else { return nil }
        return Double(text[start.upperBound..<end.lowerBound]).map { $0 / 100 }
    }
}
