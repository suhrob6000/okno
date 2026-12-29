import AppKit
import LocalAuthentication
import OknoCore
import PDFKit
import UniformTypeIdentifiers
import UserNotifications

/// Значки программ Windows на Mac: маленькие приложения, которые передают Okno свой адрес.
enum LauncherApps {
    /// У проверочной сборки своя схема, чтобы не перехватывать адреса основной.
    static let scheme: String = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        return (types?.first?["CFBundleURLSchemes"] as? [String])?.first ?? "okno"
    }()
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Windows (\(scheme == "okno" ? "Okno" : scheme))")
    }

    static func safe(_ name: String) -> String {
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return clean.isEmpty ? String(localized: "Программа") : String(clean.prefix(80))
    }
    static func location(_ launcher: Launcher) -> URL? {
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return apps.first { info($0)?["OknoURL"] as? String == address(launcher.id) }
    }
    static func address(_ id: UUID) -> String { "\(scheme)://launch/\(id.uuidString)" }
    private static func info(_ app: URL) -> NSDictionary? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) }

    static func create(_ launcher: Launcher, icon: CGImage?, program: URL? = Bundle.main.resourceURL?.appendingPathComponent("OknoLauncher"), in folder: URL = folder) throws -> URL {
        let fm = FileManager.default
        guard let program, fm.fileExists(atPath: program.path) else { throw OknoError("В этой сборке нет модуля для значков") }
        var app = folder.appendingPathComponent(safe(launcher.name) + ".app")
        var n = 2
        while fm.fileExists(atPath: app.path) { app = folder.appendingPathComponent("\(safe(launcher.name)) \(n).app"); n += 1 }
        let contents = app.appendingPathComponent("Contents")
        do {
            try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
            try fm.copyItem(at: program, to: contents.appendingPathComponent("MacOS/OknoLauncher"))
            var plist: [String: Any] = [
                "CFBundleExecutable": "OknoLauncher", "CFBundleIdentifier": "local.okno.launcher." + launcher.id.uuidString.prefix(8).lowercased(),
                "CFBundleName": launcher.name, "CFBundleDisplayName": launcher.name, "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1",
                "CFBundleVersion": "1", "LSMinimumSystemVersion": "14.0", "NSHighResolutionCapable": true, "OknoURL": address(launcher.id)]
            if let icon, writeICNS(icon, to: contents.appendingPathComponent("Resources/icon.icns")) { plist["CFBundleIconFile"] = "icon" }
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        } catch { try? fm.removeItem(at: app); throw error }
        LSRegisterURL(app as CFURL, true)
        return app
    }

    static func writeICNS(_ image: CGImage, to url: URL) -> Bool {
        let sizes = [16, 32, 128, 256, 512]
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.icns.identifier as CFString, sizes.count, nil) else { return false }
        for size in sizes {
            guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            let full = CGRect(x: 0, y: 0, width: size, height: size), side = CGFloat(size)
            if image.width < 128 {
                // Мелкий значок старой программы — на светлой плитке, как у программ Mac.
                let tile = full.insetBy(dx: side * 0.09, dy: side * 0.09)
                context.addPath(CGPath(roundedRect: tile, cornerWidth: tile.width * 0.23, cornerHeight: tile.width * 0.23, transform: nil))
                context.setFillColor(CGColor(gray: 0.97, alpha: 1))
                context.fillPath()
                context.draw(image, in: tile.insetBy(dx: tile.width * 0.17, dy: tile.width * 0.17))
            } else { context.draw(image, in: full) }
            if let scaled = context.makeImage() { CGImageDestinationAddImage(out, scaled, nil) }
        }
        return CGImageDestinationFinalize(out)
    }

    static func remove(_ launcher: Launcher) throws {
        if let app = location(launcher) { try FileManager.default.trashItem(at: app, resultingItemURL: nil) }
    }

    /// Dock читает список программ при запуске, поэтому его приходится перезапустить.
    static func addToDock(_ app: URL) throws {
        let current = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let known = current.contains {
            let url = (($0["tile-data"] as? [String: Any])?["file-data"] as? [String: Any])?["_CFURLString"] as? String
            return url.flatMap(URL.init(string:))?.standardizedFileURL.path == app.standardizedFileURL.path
        }
        guard !known else { return }
        let address = CFXMLCreateStringByEscapingEntities(nil, app.absoluteString as CFString, nil) as String
        try Shell.run("/usr/bin/defaults", ["write", "com.apple.dock", "persistent-apps", "-array-add",
            "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>\(address)</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"])
        try Shell.run("/usr/bin/killall", ["Dock"])
    }
}

/// Печать из Windows: документ приходит готовым PDF.
@MainActor
enum Printing {
    private static var windows: Set<NSWindow> = []

    static func open(_ file: URL, directly: Bool, title: String) throws {
        guard let document = PDFDocument(data: try Data(contentsOf: file)), document.pageCount > 0 else { throw OknoError("Windows прислала пустой документ для печати") }
        debugLog("print pages \(document.pageCount) text \(document.string?.prefix(80) ?? "")")
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if let page = document.page(at: 0) {
            let size = page.bounds(for: .mediaBox).size
            info.orientation = size.width > size.height ? .landscape : .portrait
        }
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { throw OknoError("Не удалось начать печать") }
        operation.jobTitle = title
        if directly, NSPrinter.printerNames.isEmpty == false {
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            guard operation.run() else { throw OknoError("Принтер не принял документ") }
            return
        }
        let view = PDFView(frame: NSRect(x: 0, y: 0, width: 640, height: 820))
        view.document = document
        view.autoScales = true
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.center()
        windows.insert(window)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { note in
            MainActor.assumeIsolated { if let closed = note.object as? NSWindow { windows.remove(closed) } }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

/// Уведомления Windows в Центре уведомлений Mac.
@MainActor
final class Toasts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Toasts()
    /// Щелчок по уведомлению: показать эту машину.
    var opened: (UUID) -> Void = { _ in }
    private var center: UNUserNotificationCenter? { Bundle.main.bundlePath.hasSuffix(".app") ? .current() : nil }

    /// Кнопки уведомления о нехватке памяти: машина и надо ли завершить её работу.
    var relief: (UUID, _ off: Bool) -> Void = { _, _ in }

    func start() {
        center?.delegate = self
        let actions = [UNNotificationAction(identifier: "pause", title: String(localized: "Поставить на паузу")),
                       UNNotificationAction(identifier: "off", title: String(localized: "Завершить работу"))]
        center?.setNotificationCategories([UNNotificationCategory(identifier: "memory", actions: actions, intentIdentifiers: [])])
    }
    func offerRelief(_ vm: VMConfig) {
        show(app: vm.name, texts: [String(localized: "Mac не хватает памяти"), String(localized: "На паузе программы в «\(vm.name)» останутся открытыми, а macOS сможет занять часть её памяти. Завершение работы освободит всю.")], vm: vm.id, category: "memory")
    }
    func show(app: String, texts: [String], vm: UUID, category: String = "") {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = texts.first ?? app
        content.subtitle = app
        content.body = texts.dropFirst().joined(separator: "\n")
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["vm": vm.uuidString]
        Task {
            // Проверочная сборка не показывает запрос разрешения.
            let options: UNAuthorizationOptions = LauncherApps.scheme == "okno" ? [.alert, .sound] : [.alert, .sound, .provisional]
            do { guard try await center.requestAuthorization(options: options) else { debugLog("notifications denied"); return } }
            catch { debugLog("notifications: \(error)"); return }
            debugLog("notification shown")
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["vm"] as? String).flatMap(UUID.init(uuidString:))
        let action = response.actionIdentifier
        if let id { await MainActor.run { ["pause", "off"].contains(action) ? relief(id, action == "off") : opened(id) } }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

enum Owner {
    /// Touch ID, Apple Watch или пароль Mac: окно показывает macOS.
    @MainActor static func confirm(_ reason: String) async -> Bool {
        NSApp.activate()
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Файлы, которые тащат из Windows на Mac. Копируются, только когда их отпустили над папкой или программой.
@MainActor
final class DragExport: NSObject, NSDraggingSource {
    struct Item { let name: String, folder: Bool }
    private var waiting: [String: (URL, (Error?) -> Void)] = [:]
    private var ready: [String: URL] = [:]
    private var requested = false
    private let request: () -> Void
    private var delegates: [Promise] = []

    init(request: @escaping () -> Void) { self.request = request }

    final class Promise: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
        let name: String
        weak var owner: DragExport?
        init(name: String, owner: DragExport) { self.name = name; self.owner = owner }
        func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType type: String) -> String { name }
        func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
            MainActor.assumeIsolated {
                guard let owner else { completionHandler(OknoError("Windows прервала передачу")); return }
                owner.write(name, to: url, completionHandler)
            }
        }
        func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { .main }
    }

    func items(_ files: [Item], at point: NSPoint) -> [NSDraggingItem] {
        files.enumerated().map { i, file in
            let type = file.folder ? UTType.folder : UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data
            let promise = Promise(name: file.name, owner: self)
            delegates.append(promise)
            let item = NSDraggingItem(pasteboardWriter: NSFilePromiseProvider(fileType: type.identifier, delegate: promise))
            let shift = CGFloat(min(i, 5) * 4)
            item.setDraggingFrame(NSRect(x: point.x - 24 + shift, y: point.y - 24 + shift, width: 48, height: 48), contents: NSWorkspace.shared.icon(for: type))
            return item
        }
    }
    func write(_ name: String, to url: URL, _ done: @escaping (Error?) -> Void) {
        waiting[name] = (url, done)
        if !requested {
            requested = true
            request()
            DispatchQueue.main.asyncAfter(deadline: .now() + 300) { self.fail(OknoError("Windows не прислала файлы за 5 минут")) }
        }
        flush()
    }
    func received(_ files: [URL]) { files.forEach { ready[$0.lastPathComponent.precomposedStringWithCanonicalMapping] = $0 }; flush(); fail(OknoError("Windows прислала не все файлы")) }
    func fail(_ error: Error) { let all = waiting.values; waiting.removeAll(); all.forEach { $0.1(error) } }
    private func flush() {
        for (name, target) in waiting {
            guard let file = ready[name.precomposedStringWithCanonicalMapping] else { continue }
            waiting[name] = nil
            do { try FileManager.default.moveItem(at: file, to: target.0); target.1(nil) } catch { target.1(error) }
        }
    }
    nonisolated func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }
}
