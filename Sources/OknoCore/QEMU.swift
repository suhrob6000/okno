import Foundation

/// Движок с 3D: QEMU, virglrenderer, ANGLE и DXMT из UTM. Direct3D гостя выполняет Metal.
public struct Engine3D: Sendable {
    public let folder: URL
    public init?(folder: URL) {
        self.folder = folder
        guard [launcher, library("qemu-aarch64-softmmu"), renderServer].allSatisfy({ FileManager.default.isReadableFile(atPath: $0) }) else { return nil }
    }
    public static let bundled: Engine3D? = {
        let custom = ProcessInfo.processInfo.environment["OKNO_ENGINE3D"].map { URL(fileURLWithPath: $0) }
        return (custom ?? Bundle.main.resourceURL?.appendingPathComponent("Engine/3d")).flatMap { Engine3D(folder: $0) }
    }()

    public var launcher: String { folder.appendingPathComponent("bin/qemu").path }
    var renderServer: String { folder.appendingPathComponent("bin/render-server").path }
    /// Всё, что нужно без 3D: установка Windows, снимки, импорт дисков.
    var qemu: QEMU? {
        let q = QEMU(system: launcher, img: folder.appendingPathComponent("bin/qemu-img").path, firmwareCode: share + "/edk2-aarch64-code.fd",
                     firmwareVars: share + "/edk2-arm-vars.fd", library: library("qemu-aarch64-softmmu"))
        return [q.img, q.firmwareCode, q.firmwareVars].allSatisfy(FileManager.default.fileExists(atPath:)) ? q : nil
    }
    var share: String { folder.appendingPathComponent("share").path }
    /// Драйвер viogpu3d для Windows ARM64, подписан Microsoft.
    public var driver: URL { folder.appendingPathComponent("driver") }
    func library(_ name: String) -> String { folder.appendingPathComponent("Frameworks/\(name).framework/Versions/A/\(name)").path }

    /// Vulkan гостя выполняет KosmicKrisp поверх Metal 4, а он есть с macOS 26.
    public var hasVulkan: Bool {
        guard #available(macOS 26, *) else { return false }
        return FileManager.default.isReadableFile(atPath: vulkanDriver)
    }
    /// Файлы Vulkan и OpenGL, которые Okno ставит в Windows.
    public var graphics: URL? {
        let folder = folder.appendingPathComponent("graphics")
        return hasVulkan && FileManager.default.fileExists(atPath: folder.appendingPathComponent("vulkan_okno.dll").path) ? folder : nil
    }
    private var vulkanDriver: String { share + "/vulkan/kosmickrisp.json" }
    private var vulkan: [String: String] {
        hasVulkan ? ["VKR_VULKAN_LIBRARY_PATH": library("vulkan.1"), "VK_DRIVER_FILES": vulkanDriver] : [:]
    }

    public func environment(cache: URL) -> [String: String] {
        let dxmt = library("dxmt-native")
        return ["ANGLE_DEFAULT_PLATFORM": "metal", "RENDER_SERVER_EXEC_PATH": renderServer, "NPT_BACKEND": "dxmt",
                "NPT_D3D11_LIBRARY_PATH": dxmt, "NPT_D3D12_LIBRARY_PATH": dxmt, "NPT_DXGI_LIBRARY_PATH": dxmt,
                "DXMT_SHADER_CACHE_PATH": cache.path, "DXMT_LOG_LEVEL": "error"].merging(vulkan) { a, _ in a }
    }
}

public struct QEMU: Sendable {
    public let system: String
    public let img: String
    public let firmwareCode: String
    public let firmwareVars: String
    /// QEMU из UTM собран библиотекой: её путь идёт первым параметром запускающей программы.
    var library: String?

    public static func locate(prefixes: [String] = ["/opt/homebrew", "/usr/local", "/opt/local"]) -> QEMU? {
        // OKNO_QEMU_PREFIX: своя сборка QEMU или имитация для тестов.
        let custom = ProcessInfo.processInfo.environment["OKNO_QEMU_PREFIX"].map { [$0] } ?? []
        if custom.isEmpty, let own = Engine3D.bundled?.qemu { return own }
        for prefix in custom + prefixes {
            // До QEMU 11 шаблон переменных назывался edk2-arm-vars.fd.
            for vars in ["edk2-aarch64-vars.fd", "edk2-arm-vars.fd"] {
                let q = QEMU(system: prefix + "/bin/qemu-system-aarch64",
                             img: prefix + "/bin/qemu-img",
                             firmwareCode: prefix + "/share/qemu/edk2-aarch64-code.fd",
                             firmwareVars: prefix + "/share/qemu/" + vars)
                if [q.system, q.img, q.firmwareCode, q.firmwareVars]
                    .allSatisfy(FileManager.default.fileExists(atPath:)) {
                    return q
                }
            }
        }
        return nil
    }

    /// В значениях параметров QEMU запятая экранируется удвоением.
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: ",", with: ",,")
    }

    public func arguments(for vm: VMConfig, paths: VMPaths, shares: String? = nil, screen: (width: Int, height: Int)? = nil,
                          engine: Engine3D? = nil, refresh: Int = 60, discard: Bool = false, bridge: Bool = false) -> [String] {
        func e(_ url: URL) -> String { Self.escape(url.path) }
        let size = screen.map { ",xres=\($0.width),yres=\($0.height)" } ?? ""
        let video: [String] = if let engine {
            // Размер окна SPICE передаёт видеокарте только при подключённом агенте. Его роль играет
            // второй порт платы: Windows им не пользуется. Мышь при этом остаётся планшетом USB.
            ["-L", engine.share,
             "-device", (vm.isWindows ? "virtio-ramfb-gl,hostmem=8G,blob=true,neptune=true" + (vm.vulkan && engine.hasVulkan ? ",venus=true" : "") : "virtio-gpu-gl-pci") + ",refresh_rate=\(refresh * 1000)" + size,
             "-spice", "unix=on,addr=\(e(paths.display)),disable-ticketing=on,image-compression=off,playback-compression=off,streaming-video=off,agent-mouse=off,gl=es",
             "-chardev", "spicevmc,id=vdagent,name=vdagent"]
                + (vm.isWindows ? ["-serial", "null", "-serial", "chardev:vdagent"] : ["-device", "virtio-serial-pci", "-device", "virtserialport,chardev=vdagent,name=com.redhat.spice.0"])
        } else {
            // Прошивка UTM не показывает экран через ramfb. virtio-ramfb видна и ей, и Windows без драйверов.
            ["-device", vm.isWindows && vm.display == .basic ? (library == nil ? "ramfb" : "virtio-ramfb") : "virtio-gpu-pci" + size,
             "-display", "none", "-vnc", "unix:\(e(paths.display))"]
        }
        var a = ((engine?.library("qemu-aarch64-softmmu") ?? library).map { [$0] } ?? []) + [
            "-name", Self.escape(vm.name),
            "-L", (firmwareCode as NSString).deletingLastPathComponent,
            "-machine", "virt,gic-version=3",   // контроллер прерываний Apple, а не программный
            "-accel", engine == nil ? "hvf" : "hvf,ipa-granule-size=0x1000",
            "-cpu", "host",
            "-smp", "cpus=\(vm.cpus),sockets=1,cores=\(vm.cpus),threads=1",
            "-m", "\(vm.memoryGB)G",
            "-rtc", vm.isWindows ? "base=localtime" : "base=utc",
            "-nodefaults",
            "-drive", "if=pflash,unit=0,format=raw,readonly=on,file=\(Self.escape(firmwareCode))",
            "-drive", "if=pflash,unit=1,format=raw,file=\(e(paths.vars))",
            // NVMe и USB: драйверы уже есть в Windows.
            "-drive", "if=none,id=disk0,format=qcow2,cache=writeback,discard=unmap,detect-zeroes=unmap\(discard ? ",snapshot=on" : ""),file=\(e(paths.disk))",
            "-device", "nvme,drive=disk0,serial=okno0,bootindex=0",
            "-device", "qemu-xhci,id=usb,p2=8,p3=8",
            "-device", "usb-kbd,bus=usb.0",
            "-device", "usb-tablet,bus=usb.0",
            "-netdev", "user,id=net0" + vm.forwards.map { ",hostfwd=tcp:\($0.lan ? "" : "127.0.0.1"):\($0.host)-:\($0.guest)" }.joined()
                + (shares.map { ",guestfwd=tcp:\(SharedFolderServer.address):445-cmd:\(Self.escape($0))" } ?? ""),
            "-device", "virtio-net-pci,netdev=net0,romfile=",
            "-qmp", "unix:\(e(paths.socket)),server=on,wait=off",
        ] + video
        // Первая карта остаётся для папок Mac и агента, вторая — в сети Mac.
        if bridge {
            a += ["-netdev", "stream,id=net1,server=off,addr.type=unix,addr.path=\(e(paths.network))",
                  "-device", "virtio-net-pci,netdev=net1,romfile=,mac=\(Bridge.mac(vm.id))"]
        }
        if vm.sound {
            a += ["-audiodev", "coreaudio,id=snd0", "-device", "intel-hda",
                  "-device", (vm.microphone ? "hda-duplex" : "hda-output") + ",audiodev=snd0"]
        }
        if !vm.isWindows {   // папки Mac для Linux: 9p вместо Samba
            for (tag, folder) in LinuxTools.tagged(vm.shares) {
                a += ["-fsdev", "local,id=\(tag),security_model=none,path=\(Self.escape(folder.path))" + (folder.readOnly ? ",readonly=on" : ""),
                      "-device", "virtio-9p-pci,fsdev=\(tag),mount_tag=\(tag)"]
            }
            a += ["-device", "virtio-rng-pci"]
            // Гостевой агент QEMU поправляет часы после паузы и сна Mac.
            a += (engine == nil ? ["-device", "virtio-serial-pci"] : [])
                + ["-chardev", "socket,id=qga,path=\(e(paths.guestAgent)),server=on,wait=off", "-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0"]
        }
        func cdrom(_ id: String, _ file: String, boot: Bool = false) {
            a += ["-drive", "if=none,id=\(id),media=cdrom,format=raw,readonly=on,file=\(Self.escape(file))",
                  "-device", "usb-storage,bus=usb.0,drive=\(id)" + (boot ? ",bootindex=1" : "")]
        }
        if vm.installing {
            if let iso = vm.windowsISO { cdrom("cdwin", iso, boot: true) }
        }
        // Установщик Debian принимает второй диск за диск с пакетами и останавливается с ошибкой.
        if vm.isWindows || !vm.installing { cdrom("cdtools", paths.answerISO.path) }
        if let iso = vm.driversISO { cdrom("cddrv", iso) }
        return a
    }

    public func createFiles(for vm: VMConfig, paths: VMPaths) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        try fm.copyItem(atPath: firmwareVars, toPath: paths.vars.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.vars.path)
        try Shell.run(img, ["create", "-q", "-f", "qcow2", paths.disk.path, "\(vm.diskGB)G"])
        try AnswerFile.refresh(for: vm, paths: paths)
    }

    /// Диск другой программы: Parallels, VMware, VirtualBox, Hyper-V. Исходный файл только читается.
    public static func diskImage(in url: URL) throws -> (path: String, format: String) {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) else { throw OknoError("Файл не найден") }
        if folder.boolValue {   // .pvm и .hdd у Parallels — папки
            let files = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                .filter { ["hds", "vmdk", "vhdx", "qcow2", "vdi"].contains($0.pathExtension.lowercased()) }
            guard let first = files.first else { throw OknoError("В «\(url.lastPathComponent)» нет диска") }
            guard files.count == 1 else { throw OknoError("У этой машины несколько дисков или снимки. Удалите снимки в исходной программе и повторите импорт.") }
            return try diskImage(in: first)
        }
        let formats = ["hds": "parallels", "hdd": "parallels", "vmdk": "vmdk", "vhd": "vpc", "vhdx": "vhdx", "vdi": "vdi", "qcow2": "qcow2", "img": "raw", "raw": "raw"]
        guard let format = formats[url.pathExtension.lowercased()] else { throw OknoError("Неизвестный формат диска: .\(url.pathExtension)") }
        return (url.path, format)
    }

    public func importDisk(_ source: URL, for vm: inout VMConfig, paths: VMPaths) throws {
        struct Info: Decodable { var size: Int; enum CodingKeys: String, CodingKey { case size = "virtual-size" } }
        let disk = try Self.diskImage(in: source)
        let info = try JSONDecoder().decode(Info.self, from: Shell.run(img, ["info", "-U", "-f", disk.format, "--output=json", disk.path]))
        vm.diskGB = Int((Double(info.size) / 1_073_741_824).rounded(.up))
        let fm = FileManager.default
        try fm.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        try fm.copyItem(atPath: firmwareVars, toPath: paths.vars.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.vars.path)
        try Shell.run(img, ["convert", "-f", disk.format, "-O", "qcow2", disk.path, paths.disk.path])
        try AnswerFile.refresh(for: vm, paths: paths)
    }

    /// Увеличивает диск. Раздел внутри Windows расширяют в «Управлении дисками».
    public func growDisk(to gigabytes: Int, paths: VMPaths) throws {
        try Shell.run(img, ["resize", "-f", "qcow2", paths.disk.path, "\(gigabytes)G"])
    }

    // MARK: Снимки (только у выключенной машины)

    public func snapshots(paths: VMPaths) throws -> [Snapshot] {
        struct Info: Decodable { var snapshots: [Snapshot]? }
        let data = try Shell.run(img, ["info", "-U", "--output=json", paths.disk.path])
        return try JSONDecoder().decode(Info.self, from: data).snapshots ?? []
    }

    /// action: -c создать, -a вернуться, -d удалить
    public func snapshot(_ action: String, _ name: String, paths: VMPaths) throws {
        // Диск мог ещё не освободиться: его только что читали или машина едва закрылась.
        for attempt in 0..<10 {
            do { try Shell.run(img, ["snapshot", action, name, paths.disk.path]); return }
            catch { guard attempt < 9, error.localizedDescription.contains("lock") else { throw error }; Thread.sleep(forTimeInterval: 0.5) }
        }
    }
}

/// Снимки работающей машины: диск освобождать не нужно. Состояние диска как после внезапного отключения питания,
/// NTFS такое переживает; память и открытые программы в снимок не входят.
public enum LiveSnapshots {
    public static let prefix = "Авто "
    public static func list(socket: String) throws -> [Snapshot] {
        let blocks = try QMP.execute("query-block", socket: socket) as? [[String: Any]] ?? []
        let image = (blocks.first { $0["device"] as? String == "disk0" }?["inserted"] as? [String: Any])?["image"] as? [String: Any]
        return (image?["snapshots"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String, let name = $0["name"] as? String, let date = $0["date-sec"] as? NSNumber else { return nil }
            return Snapshot(id: id, name: name, date: date.doubleValue)
        }
    }
    public static func create(_ name: String, socket: String) throws {
        try QMP.execute("blockdev-snapshot-internal-sync", ["device": "disk0", "name": name], socket: socket)
    }
    public static func delete(_ name: String, socket: String) throws {
        try QMP.execute("blockdev-snapshot-delete-internal-sync", ["device": "disk0", "name": name], socket: socket)
    }

    /// Что сделать сейчас: нужен ли новый снимок и какие автоматические уже лишние. Ручные не трогаем никогда.
    public static func plan(_ all: [Snapshot], keep: Int, now: Date = .now) -> (create: Bool, delete: [Snapshot]) {
        let auto = all.filter { $0.name.hasPrefix(prefix) }.sorted { $0.date > $1.date }
        guard keep > 0 else { return (false, []) }
        let due = auto.first.map { now.timeIntervalSince1970 - $0.date > 20 * 3600 } ?? true
        return (due, Array(auto.dropFirst(due ? keep - 1 : keep)))
    }
}

public struct Snapshot: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let date: TimeInterval
    enum CodingKeys: String, CodingKey { case id, name, date = "date-sec" }
}
