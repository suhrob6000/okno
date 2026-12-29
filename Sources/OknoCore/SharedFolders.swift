import Foundation

public struct SharedFolder: Codable, Hashable, Identifiable, Sendable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var readOnly = false

    public init(path: String) {
        self.path = path
        let bad = CharacterSet(charactersIn: "[]/\\:*?\"<>|+=;,%").union(.controlCharacters)
        let clean = (path as NSString).lastPathComponent.components(separatedBy: bad).joined()
        name = clean.isEmpty ? "Folder" : String(clean.prefix(60))
    }

    public static var defaults: [SharedFolder] {
        ["Desktop", "Documents", "Downloads"].map { SharedFolder(path: NSHomeDirectory() + "/" + $0) }
    }
}

/// Папки Mac для гостя. На каждое подключение QEMU запускает отдельный smbd и говорит с ним
/// через его стандартный ввод, поэтому на Mac не открывается ни одного порта.
/// Пароль новый при каждом запуске машины.
public struct SharedFolderServer: Sendable {
    static var smbd: String? { Tools.path("smbd") }
    static var pdbedit: String? { Tools.path("pdbedit") }
    /// Имя, под которым Windows видит Mac (строка в hosts гостя), и адрес во внутренней сети QEMU.
    public static let host = "Mac", address = "10.0.2.4", root = "Home"
    /// Скрытая папка для буфера обмена и документов, которые открываются на Mac.
    public static let exchangeName = "Okno$"

    public let user = NSUserName()
    public let password: String
    private let smbd: String
    let folder: URL
    let folders: [SharedFolder]
    public var exchange: URL { folder.appendingPathComponent("exchange") }

    public static var isAvailable: Bool {
        smbd != nil && pdbedit != nil
    }

    /// Команда для guestfwd; кавычки разбирает libslirp.
    public var command: String {
        "'\(smbd)' -l '\(folder.path)' -s '\(folder.path)/smb.conf'"
    }

    public init(folders: [SharedFolder], folder: URL) throws {
        guard let smbd = Self.smbd, let pdbedit = Self.pdbedit else { throw OknoError("В этой копии Okno нет Samba. Скачайте Okno заново.") }
        self.smbd = smbd
        self.folder = folder
        password = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
        let fm = FileManager.default
        Self.clear(folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Корень \\Mac\Home: внутри ссылки на выбранные папки, сама домашняя папка не открывается.
        // Папок «только чтение» здесь нет: запрет действует на общий ресурс целиком, их адрес \\Mac\Имя.
        let root = folder.appendingPathComponent("root")
        for sub in ["root", "private", "lock", "state", "cache", "pid", "rpc", "exchange"] {
            try fm.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        let unique = Self.unique(folders)
        self.folders = unique
        for f in unique where !f.readOnly {
            try fm.createSymbolicLink(atPath: root.appendingPathComponent(f.name).path,
                                      withDestinationPath: f.path)
        }
        try Self.config(folders: unique, folder: folder.path, user: user)
            .write(to: folder.appendingPathComponent("smb.conf"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        try Shell.run(pdbedit, ["-s", folder.path + "/smb.conf", "-a", "-t", "-u", user],
                      input: "\(password)\n\(password)\n")
    }

    static func unique(_ folders: [SharedFolder]) -> [SharedFolder] {
        var seen: Set<String> = [root.lowercased(), exchangeName.lowercased(), "global", "homes", "printers", "ipc$"]
        return folders.map { f in
            var f = f
            let base = f.name
            var n = 2
            while !seen.insert(f.name.lowercased()).inserted { f.name = "\(base) \(n)"; n += 1 }
            return f
        }
    }

    static func config(folders: [SharedFolder], folder: String, user: String) -> String {
        func e(_ s: String) -> String { s.replacingOccurrences(of: "%", with: "%%") }
        var text = """
        [global]
        server role = standalone server
        netbios name = MAC
        security = user
        map to guest = Never
        restrict anonymous = 2
        server min protocol = SMB3
        passdb backend = tdbsam:\(e(folder))/private/passdb.tdb
        private dir = \(e(folder))/private
        lock directory = \(e(folder))/lock
        state directory = \(e(folder))/state
        cache directory = \(e(folder))/cache
        pid directory = \(e(folder))/pid
        ncalrpc dir = \(e(folder))/rpc
        log file = \(e(folder))/smbd.log
        max log size = 1000
        load printers = no
        printing = bsd
        printcap name = /dev/null
        disable spoolss = yes
        usershare max shares = 0
        host msdfs = no
        smb3 unix extensions = no
        unix extensions = no
        wide links = no
        map archive = no
        store dos attributes = no
        ea support = no
        smb3 directory leases = no
        smb2 leases = no
        level2 oplocks = no
        oplocks = no
        nt acl support = no
        acl allow execute always = yes
        use sendfile = no
        veto files = /.DS_Store/._*/
        delete veto files = yes
        hide dot files = yes

        [\(root)]
        path = \(e(folder))/root
        wide links = yes
        read only = no
        create mask = 0644
        directory mask = 0755
        valid users = \(user)

        """
        text += """
        [\(exchangeName)]
        path = \(e(folder))/exchange
        browseable = no
        read only = no
        valid users = \(user)
        create mask = 0600
        directory mask = 0700

        """
        for f in folders where !f.path.contains("\n") {
            text += """
            [\(f.name)]
            path = \(e(f.path))
            read only = \(f.readOnly ? "yes" : "no")
            valid users = \(user)
            create mask = 0644
            directory mask = 0755

            """
        }
        return text
    }

    /// Сообщение агенту, чтобы он подключил папки.
    public var message: [String: Any] {
        ["t": "share", "host": Self.host, "root": Self.root, "exchange": Self.exchangeName, "user": user, "password": password]
    }
    /// Пути Windows для файлов Mac. Файлы из общих папок передаются по месту,
    /// остальные клонируются в папку обмена (на APFS мгновенно и без расхода места).
    /// readOnly: копию нельзя изменить, иначе правки незаметно остались бы во временной папке.
    public func windowsPaths(for files: [URL], readOnly: Bool = false) throws -> [String] {
        let fm = FileManager.default
        let disks = volumes()
        prune()
        var drop: URL?
        return try files.map { file in
            let path = file.standardizedFileURL.path
            if let f = folders.first(where: { path.hasPrefix($0.path + "/") }) {
                return "\\\\\(Self.host)\\\(f.name)\\" + path.dropFirst(f.path.count + 1).replacingOccurrences(of: "/", with: "\\")
            }
            if let disk = disks.first(where: { path.hasPrefix($0.value + "/") }) {
                return "\\\\\(Self.host)\\\(Self.root)\\\(disk.key)\\" + path.dropFirst(disk.value.count + 1).replacingOccurrences(of: "/", with: "\\")
            }
            if drop == nil {
                drop = exchange.appendingPathComponent(UUID().uuidString)
                try fm.createDirectory(at: drop!, withIntermediateDirectories: true)
            }
            let copy = drop!.appendingPathComponent(file.lastPathComponent)
            try fm.copyItem(at: file, to: copy)
            if readOnly, (try? copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
            }
            return "\\\\\(Self.host)\\\(Self.exchangeName)\\\(drop!.lastPathComponent)\\\(file.lastPathComponent)"
        }
    }

    private var rootFolder: URL { folder.appendingPathComponent("root") }
    /// Флешки, которые сейчас видны в \\Mac\Home: имя папки и путь на Mac.
    func volumes() -> [String: String] {
        var result: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: rootFolder.path)) ?? [] {
            if let to = try? FileManager.default.destinationOfSymbolicLink(atPath: rootFolder.appendingPathComponent(name).path),
               to.hasPrefix("/Volumes/"), !folders.contains(where: { $0.path == to }) { result[name] = to }
        }
        return result
    }
    /// Показывает в Windows ровно эти флешки. Папки, выбранные пользователем, не трогает.
    public func show(volumes wanted: [URL]) throws {
        let fm = FileManager.default, now = volumes()
        let paths = Set(wanted.map(\.path)).subtracting(folders.map(\.path))
        guard paths != Set(now.values) else { return }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootFolder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: rootFolder.path) }
        for (name, path) in now where !paths.contains(path) { try fm.removeItem(at: rootFolder.appendingPathComponent(name)) }
        for path in paths.subtracting(now.values).sorted() {
            let base = SharedFolder(path: path).name
            var name = base, n = 2
            while (try? fm.attributesOfItem(atPath: rootFolder.appendingPathComponent(name).path)) != nil { name = "\(base) \(n)"; n += 1 }
            try fm.createSymbolicLink(atPath: rootFolder.appendingPathComponent(name).path, withDestinationPath: path)
        }
    }

    /// Файлы, которые прислала Windows. Имя папки приходит из гостя, поэтому проверяется.
    public func received(_ id: String) -> [URL] {
        guard id.count == 32, id.allSatisfy(\.isHexDigit) else { return [] }
        let list = (try? FileManager.default.contentsOfDirectory(
            at: exchange.appendingPathComponent(id), includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
        return list.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false }
    }

    /// Старое из папки обмена убираем через час.
    private func prune() {
        let old = Date(timeIntervalSinceNow: -3600)
        for item in (try? FileManager.default.contentsOfDirectory(at: exchange, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now < old {
            try? FileManager.default.removeItem(at: item)
        }
    }
    public func remove() { Self.clear(folder) }
    /// Удаляет служебную папку; ссылки на папки Mac удаляются как ссылки, без содержимого.
    public static func clear(_ folder: URL) {
        let root = folder.appendingPathComponent("root").path
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root)
        try? FileManager.default.removeItem(at: folder)
    }
}
