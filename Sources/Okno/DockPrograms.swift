import AppKit
import CryptoKit
import OknoCore

/// Программа Windows, у которой сейчас есть окна.
struct GuestProgram: Hashable { let path, name: String; var key: String { SHA256.hash(data: Data(path.lowercased().utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() } }

/// Значки открытых программ Windows в Dock и ⌘Tab на время Coherence. Окна держит Okno, поэтому каждый значок —
/// маленькая программа, которая при выборе просит Okno показать нужные окна.
@MainActor
final class DockPrograms {
    private struct Machine: Codable { var address: String, owner: Int32, apps: [String] }
    private let id: UUID, folder: URL, file: URL
    private let icon: (String) async -> CGImage?
    private var windows: [Int: GuestProgram] = [:]
    private var running: [String: NSRunningApplication] = [:], starting: Set<String> = []
    private var stopped = false

    init?(vm: VMConfig, icon: @escaping (String) async -> CGImage?) {
        guard let caches = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        id = vm.id
        self.icon = icon
        folder = caches.appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "local.okno.app")/Dock")
        file = FileManager.default.temporaryDirectory.appendingPathComponent("okno-dock-\(vm.id.uuidString.prefix(8)).json")
        let machine = Machine(address: "\(LauncherApps.scheme)://program/\(id.uuidString)/", owner: getpid(), apps: [])
        guard (try? JSONEncoder().encode(machine).write(to: file, options: .atomic)) != nil else { return nil }
    }

    func update(_ list: [[Any]]) {
        windows = Dictionary(list.compactMap { i in
            guard i.count == 3, let id = (i[0] as? NSNumber)?.intValue, let path = i[1] as? String, !path.isEmpty, let name = i[2] as? String, !name.isEmpty else { return nil }
            return (id, GuestProgram(path: path, name: name))
        }, uniquingKeysWith: { a, _ in a })
        // Программа могла закрыть одно окно и тут же открыть другое.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.settle() }
    }
    func ids(_ key: String) -> Set<Int> { Set(windows.filter { $0.value.key == key }.map(\.key)) }

    private func settle() {
        guard !stopped else { return }
        let wanted = Dictionary(windows.values.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for (key, app) in running where wanted[key] == nil { kill(app.processIdentifier, SIGTERM); running[key] = nil }
        for (key, program) in wanted where running[key] == nil && !starting.contains(key) {
            starting.insert(key)
            Task {
                defer { starting.remove(key) }
                guard let app = try? await bundle(program) else { return }
                let how = NSWorkspace.OpenConfiguration()
                how.activates = false
                how.addsToRecentItems = false
                how.createsNewApplicationInstance = true
                how.arguments = [file.path, key]
                guard let started = try? await NSWorkspace.shared.openApplication(at: app, configuration: how) else { return }
                if stopped || ids(key).isEmpty { kill(started.processIdentifier, SIGTERM) } else { running[key] = started }
            }
        }
    }

    private func bundle(_ program: GuestProgram) async throws -> URL {
        let app = folder.appendingPathComponent("\(program.key)/\(LauncherApps.safe(program.name)).app")
        guard let binary = Bundle.main.resourceURL?.appendingPathComponent("Start.app/Contents/MacOS/OknoStart") else { throw OknoError("В этой сборке нет модуля для значков") }
        let copy = app.appendingPathComponent("Contents/MacOS/OknoStart")
        // После обновления Okno модуль другой: значок собираем заново.
        if FileManager.default.contentsEqual(atPath: binary.path, andPath: app.appendingPathComponent("Contents/Resources/source").path) { return app }
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
        let picture = await icon(program.path)
        try await Task.detached {
            let fm = FileManager.default
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try fm.copyItem(at: binary, to: copy)
            try fm.copyItem(at: binary, to: app.appendingPathComponent("Contents/Resources/source"))   // подпись меняет сам модуль, сравнивать его нельзя
            var plist: [String: Any] = ["CFBundleExecutable": "OknoStart", "CFBundleIdentifier": "local.okno.program.\(program.key)", "CFBundleName": program.name,
                                        "CFBundleDisplayName": program.name, "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "1",
                                        "LSMinimumSystemVersion": "14.0", "NSHighResolutionCapable": true]
            if let picture, LauncherApps.writeICNS(picture, to: app.appendingPathComponent("Contents/Resources/icon.icns")) { plist["CFBundleIconFile"] = "icon" }
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
            try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        }.value
        return app
    }

    func quit() {
        stopped = true
        running.values.forEach { kill($0.processIdentifier, SIGTERM) }
        running = [:]
        try? FileManager.default.removeItem(at: file)
    }
}
