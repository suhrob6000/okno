import AppKit
import OknoCore

/// Значок «Пуск» в Dock на время Coherence — отдельная маленькая программа внутри Okno.
@MainActor
final class StartApp {
    private struct Machine: Codable { var address: String, owner: Int32, apps: [String] }
    private let id: UUID, file: URL
    private var running: NSRunningApplication?
    private var stopped = false

    init?(vm: VMConfig, apps: [GuestApp]) {
        guard let app = Bundle.main.resourceURL?.appendingPathComponent("Start.app"), FileManager.default.fileExists(atPath: app.path) else { return nil }
        id = vm.id
        file = FileManager.default.temporaryDirectory.appendingPathComponent("okno-start-\(vm.id.uuidString.prefix(8)).json")
        save(apps)
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false
        how.addsToRecentItems = false
        how.createsNewApplicationInstance = true
        how.arguments = [file.path]
        NSWorkspace.shared.openApplication(at: app, configuration: how) { [weak self] app, _ in
            Task { @MainActor in
                if let self, !self.stopped { self.running = app } else { app?.terminate() }
            }
        }
    }
    func save(_ apps: [GuestApp]) {
        let machine = Machine(address: "\(LauncherApps.scheme)://start/\(id.uuidString)/", owner: getpid(), apps: apps.map(\.name))
        try? JSONEncoder().encode(machine).write(to: file, options: .atomic)
    }
    func quit() {
        stopped = true
        running?.terminate()
        running = nil
    }
}
