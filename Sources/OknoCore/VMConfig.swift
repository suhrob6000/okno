import Foundation

public enum DisplayDevice: String, Codable, CaseIterable, Sendable {
    /// Простой фреймбуфер: работает без драйверов, нужен для установки.
    case basic
    /// virtio-gpu: требует драйвер viogpudo внутри Windows.
    case virtio
}

public enum ViewMode: String, Codable, CaseIterable, Sendable { case window, fullscreen, coherence, picture }

/// Что делать с Windows, когда закрывают её окно.
public enum CloseAction: String, Codable, CaseIterable, Sendable { case keep, pause, shutdown }

public struct PortForward: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var host: Int
    public var guest: Int
    /// true — порт открыт для всей локальной сети, иначе только для этого Mac.
    public var network: Bool?
    public var lan: Bool { get { network ?? false } set { network = newValue } }
    public init(host: Int, guest: Int) { self.host = host; self.guest = guest }
}

/// Программа Windows, у которой есть свой значок на Mac.
public struct Launcher: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var path: String
    public init(name: String, path: String) { self.name = name; self.path = path }
}

public struct ScreenSize: Codable, Hashable, Sendable {
    public var width, height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

/// Когда Windows пора поставить на паузу.
public enum Idle {
    /// cpu — загрузка за последние минуты; работающую без человека Windows не трогаем.
    public static func shouldPause(after minutes: Int, idle: TimeInterval, cpu: [Int]) -> Bool {
        guard minutes > 0, idle >= Double(minutes * 60), !cpu.isEmpty else { return false }
        return cpu.reduce(0, +) / cpu.count < 15
    }
}

/// Движок упал посреди работы: один раз запускаем машину снова сами.
public enum Recovery {
    /// ran — сколько машина проработала, sinceLast — сколько прошло с прошлого такого запуска.
    /// Если она падает сразу или снова и снова, повторять бесполезно: пусть решает человек.
    public static func shouldRestart(status: Int32, ran: TimeInterval, sinceLast: TimeInterval?) -> Bool {
        status != 0 && ran >= 60 && (sinceLast ?? .infinity) >= 1800
    }
}

public struct VMConfig: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var cpus: Int
    public var memoryGB: Int
    public var diskGB: Int
    public var windowsISO: String?
    public var driversISO: String?
    public var display: DisplayDevice = .basic
    /// Пока true, подключены установочные образы и файл ответов.
    public var installing = true
    /// Ключ, по которому Okno узнаёт агента этой машины.
    public var token = UUID().uuidString + UUID().uuidString
    public var profile: Profile = .custom
    public var mode: ViewMode = .window
    public var sound = true
    public var microphone = false
    public var clipboard = true
    public var clipboardFlow: ClipboardMode?
    /// Направление общего буфера; clipboard = false остаётся выключателем и для прежних версий.
    public var clipboardMode: ClipboardMode {
        get { clipboard ? clipboardFlow ?? .both : .off }
        set { clipboard = newValue != .off; if newValue != .off { clipboardFlow = newValue } }
    }
    /// Чем открывать документы Windows: группа и «auto», «windows», «mac» или путь к программе Mac.
    public var openers: [String: String]?
    public var commandIsControl = true
    public var retina = false
    public var showTaskbar = false
    public var forwards: [PortForward] = []
    /// nil у машин, созданных до появления общих папок: для них действует набор по умолчанию.
    public var sharedFolders: [SharedFolder]?
    /// Новые настройки хранятся как необязательные: так читаются машины прежних версий.
    public var acceleration: Bool?
    public var vulkanGL: Bool?
    public var closing: CloseAction?
    public var autostart: Bool?
    public var idleMinutes: Int?
    public var color: Int?
    public var snapshotsKept: Int?
    public var backup: BackupPlan?
    /// Когда закончилась последняя копия: диск с ней может быть отключён.
    public var lastBackup: Date?
    /// Программы, закреплённые наверху главного окна.
    public var favorites: [Launcher]?
    /// Программы, которые открываются сами, когда Windows запускается вместе с Okno.
    public var startApps: [Launcher]?
    public var pinch: Bool?
    /// Щипок на трекпаде меняет масштаб в программах Windows, как Ctrl с колесом.
    public var pinchZooms: Bool { get { pinch ?? true } set { pinch = newValue } }
    public var toasts: Bool?
    public var protected: Bool?
    public var bridge: Bool?
    public var volumes: Bool?
    public var quietPrint: Bool?
    public var launchers: [Launcher]?
    public var themeSync: Bool?
    public var layoutSync: Bool?
    public var layoutApps: Bool?
    public var dockIcons: Bool?
    /// В Coherence у каждой открытой программы Windows свой значок в Dock и ⌘Tab.
    public var showsDockIcons: Bool { get { dockIcons ?? false } set { dockIcons = newValue } }
    /// Светлая и тёмная тема Windows, как на Mac.
    public var followsTheme: Bool { get { themeSync ?? true } set { themeSync = newValue } }
    /// Язык ввода у Mac и Windows общий.
    public var followsLayout: Bool { get { layoutSync ?? true } set { layoutSync = newValue } }
    /// Каждая программа Windows помнит свою раскладку.
    public var layoutPerApp: Bool { get { layoutApps ?? false } set { layoutApps = newValue } }
    /// nil у машин прежних версий: тогда была только Windows.
    public var guest: GuestSystem?
    public var system: GuestSystem { get { guest ?? .windows } set { guest = newValue } }
    public var isWindows: Bool { system.isWindows }
    /// Образ ещё качается: код языка для Windows, пустая строка для Linux.
    public var download: String?
    /// Программы, которые открывали последними, для центра управления.
    public var recentApps: [Launcher]?
    public var recent: [Launcher] { get { recentApps ?? [] } set { recentApps = newValue } }
    /// Редакция Windows, которую поставит установщик; nil — спросит сам.
    public var edition: WindowsEdition?
    /// Загрузку остановил человек: сама она больше не начнётся.
    public var downloadStopped: Bool?
    /// Имя местной учётной записи Windows; пустое — вход настраивает сам мастер Windows.
    public var account: String?
    /// Windows не принимает эти знаки в имени и имена длиннее 20 знаков.
    public static func validAccount(_ name: String) -> Bool {
        name.count <= 20 && !name.contains { "\"/\\[]:;|=,+*?<>@%".contains($0) || $0.isNewline }
            && (name.isEmpty || name.contains { $0 != "." && $0 != " " })
            && !["administrator", "guest", "system", "администратор", "гость", "none"].contains(name.lowercased())
    }
    /// nil — разрешение и масштаб подбирает Okno по размеру окна.
    public var screenSize: ScreenSize?
    public var screenScale: Int?
    /// В Coherence разрешение другое, поэтому и масштаб свой.
    public var coherenceScale: Int?
    /// Coherence на всех мониторах Mac или только на одном.
    public var allScreens: Bool?
    public var usesAllScreens: Bool { get { allScreens ?? true } set { allScreens = newValue } }
    public static let scales = [100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500]
    /// Разрешение и масштаб для окна Windows; width и height — в точках Mac, k — точность экрана.
    public func guestScreen(width: Double, height: Double, k: Double, coherence: Bool) -> (width: Int, height: Int, scale: Int) {
        // В Coherence окна Windows стоят точно на экране Mac, поэтому размер там всегда свой.
        let screenScale = coherence ? coherenceScale : screenScale
        if let size = screenSize, !coherence {
            let natural = Double(size.width) / max(1, width) * 100
            return (size.width, size.height, screenScale ?? Self.scales.min { abs(Double($0) - natural) < abs(Double($1) - natural) }!)
        }
        // Ширина кратна 8: иначе драйвер выбирает соседний режим.
        return (Int(width * k) / 8 * 8, Int(height * k) / 2 * 2, screenScale ?? Int(k * 100))
    }
    /// Сколько ежедневных снимков хранить; 0 — не делать.
    public var dailySnapshots: Int { get { snapshotsKept ?? 3 } set { snapshotsKept = newValue } }
    public var notifications: Bool { get { toasts ?? true } set { toasts = newValue } }
    /// Перед показом Windows нужен Touch ID или пароль Mac.
    public var needsAuth: Bool { get { protected ?? false } set { protected = newValue } }
    /// Windows видна в локальной сети как отдельный компьютер.
    public var bridged: Bool { get { bridge ?? false } set { bridge = newValue } }
    public var sharesVolumes: Bool { get { volumes ?? true } set { volumes = newValue } }
    /// Печатать сразу на принтер по умолчанию, без окна печати.
    public var printsDirectly: Bool { get { quietPrint ?? false } set { quietPrint = newValue } }
    public var pinned: [Launcher] { get { launchers ?? [] } set { launchers = newValue } }
    /// Видеокарта с 3D: рабочий стол Windows рисует графический процессор Mac.
    public var accelerated: Bool {
        get { acceleration ?? true }
        set { acceleration = newValue }
    }
    /// Vulkan и OpenGL для программ Windows. Работает только вместе с ускорением 3D.
    public var vulkan: Bool { get { vulkanGL ?? true } set { vulkanGL = newValue } }
    public var onClose: CloseAction {
        get { closing ?? .keep }
        set { closing = newValue }
    }
    public var startsWithApp: Bool {
        get { autostart ?? false }
        set { autostart = newValue }
    }
    /// Через сколько минут без дела Windows встаёт на паузу; 0 — никогда.
    public var pauseAfter: Int {
        get { idleMinutes ?? 15 }
        set { idleMinutes = newValue }
    }
    public var shares: [SharedFolder] {
        get { sharedFolders ?? SharedFolder.defaults }
        set { sharedFolders = newValue }
    }

    public init(name: String, cpus: Int, memoryGB: Int, diskGB: Int,
                windowsISO: String?, driversISO: String?) {
        self.name = name
        self.cpus = cpus
        self.memoryGB = memoryGB
        self.diskGB = diskGB
        self.windowsISO = windowsISO
        self.driversISO = driversISO
    }
}

/// Файлы одной машины на диске.
public struct VMPaths: Sendable {
    public let folder: URL
    let id: UUID

    public init(root: URL, id: UUID) {
        folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        self.id = id
    }

    public var config: URL { folder.appendingPathComponent("config.json") }
    public var disk: URL { folder.appendingPathComponent("disk.qcow2") }
    public var vars: URL { folder.appendingPathComponent("efi-vars.fd") }
    public var answerISO: URL { folder.appendingPathComponent("answer.iso") }
    public var log: URL { folder.appendingPathComponent("qemu.log") }
    /// Путь к unix-сокету ограничен 104 байтами, поэтому он во временной папке.
    public var socket: URL { temporary("qmp") }
    /// Список программ и их значки: видны и пока Windows выключена.
    public var programs: URL { folder.appendingPathComponent("programs", isDirectory: true) }
    public var display: URL { temporary("vnc") }
    public var shares: URL { temporary("smb") }
    public var network: URL { temporary("net") }
    public var guestAgent: URL { temporary("qga") }
    public var answerVersion: URL { folder.appendingPathComponent("answer.version") }
    private func temporary(_ kind: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("okno-\(id.uuidString.prefix(8)).\(kind)")
    }
}
