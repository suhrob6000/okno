import SwiftUI
import OknoCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var store: Store? { didSet { if let store { let work = waiting; waiting = []; work.forEach { $0(store) } } } }
    /// Адреса и файлы, с которыми Okno запустили: главное окно ещё не готово.
    @MainActor private static var waiting: [(Store) -> Void] = []
    @MainActor private static func whenReady(_ work: @escaping (Store) -> Void) { if let store { work(store) } else { waiting.append(work) } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == LauncherApps.scheme { Self.whenReady { $0.launch(address: url) } }
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { Self.whenReady { $0.open(files: files) } }
    }
    /// Пункт «Открыть в Windows» в меню Finder.
    @MainActor @objc func openInWindows(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { Self.whenReady { $0.open(files: files) } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let backups = Self.store?.backups, backups.job != nil {
            let alert = NSAlert()
            alert.messageText = String(localized: "Идёт резервная копия")
            alert.informativeText = String(localized: "Если выйти сейчас, эту копию придётся сделать заново. Прежние копии останутся.")
            alert.addButton(withTitle: String(localized: "Продолжить копию"))
            alert.addButton(withTitle: String(localized: "Остановить и выйти"))
            if alert.runModal() == .alertSecondButtonReturn { backups.cancel { NSApp.terminate(nil) } }
            return .terminateCancel
        }
        guard let store = Self.store, store.hasRunning || store.isBusy else { Self.store?.cancelLoading(); return .terminateNow }
        let alert = NSAlert()
        alert.messageText = store.hasRunning ? String(localized: "Есть работающие машины") : store.busy ?? String(localized: "Машина запускается")
        alert.informativeText = store.hasRunning ? String(localized: "Okno завершит их работу и закроется. Сначала сохраните документы, открытые в машинах.") : String(localized: "Дождитесь окончания, иначе файлы машины могут повредиться.")
        guard store.hasRunning else { alert.runModal(); return .terminateCancel }
        alert.addButton(withTitle: String(localized: "Завершить работу и выйти"))
        alert.addButton(withTitle: String(localized: "Отмена"))
        // Windows выключается сама и может спросить о несохранённом, поэтому Okno закроется, когда выключится последняя машина.
        if alert.runModal() == .alertFirstButtonReturn { store.quitWhenOff() }
        return .terminateCancel
    }
}

@main
struct OknoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var tools = ToolBox()
    @AppStorage("menuBar") private var menuBar = true

    var body: some Scene {
        Window("Okno", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(tools)
                .frame(minWidth: 880, minHeight: 640)
                .onAppear {
                    guard AppDelegate.store == nil else { return }
                    AppDelegate.store = store
                    store.startAutomatic()
                    Updater.shared.start()
                    HotKeys.shared.start(store)
                }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateCommands()
                Toggle("Показывать Okno в строке меню", isOn: $menuBar)
                Button("Удалить скачанные образы…") { store.removeImages() }
            }
            CommandGroup(after: .help) { Button("Собрать отчёт о работе…") { store.saveReport() } }
            CommandMenu("Машина") { ModeCommands(store: store) }
        }
        // Из Coherence главного окна не видно, поэтому управление есть и в строке меню.
        MenuBarExtra("Okno", systemImage: "macwindow.on.rectangle", isInserted: $menuBar) { ControlCenter(store: store, tools: tools) }
            .menuBarExtraStyle(.window)
        Settings { HotKeysView(store: store).navigationTitle("Сочетания клавиш") }
    }
}

private struct ModeCommands: View {
    @ObservedObject var store: Store

    /// Машина активного окна, иначе единственная работающая.
    private func toggle(_ mode: ViewMode) {
        let running = Array(store.sessions.values)
        guard let session = running.first(where: { $0.isKey }) ?? (running.count == 1 ? running[0] : nil) else { return }
        session.setMode(session.mode == mode ? .window : mode)
    }
    var body: some View {
        Button("Coherence вкл./выкл.") { toggle(.coherence) }
            .keyboardShortcut("c", modifiers: [.control, .command]).disabled(store.sessions.isEmpty)
        Button("Полный экран вкл./выкл.") { toggle(.fullscreen) }
            .keyboardShortcut("f", modifiers: [.control, .command]).disabled(store.sessions.isEmpty)
        Button("Картинка в картинке вкл./выкл.") { toggle(.picture) }
            .keyboardShortcut("p", modifiers: [.control, .command]).disabled(store.sessions.isEmpty)
    }
}
