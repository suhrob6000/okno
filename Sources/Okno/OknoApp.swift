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
        guard Self.store?.hasRunning == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Есть работающие машины"
        alert.informativeText = "Сначала завершите работу Windows, иначе можно потерять данные."
        alert.runModal()
        return .terminateCancel
    }
}

@main
struct OknoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var tools = ToolBox()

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
                }
        }
        .commands {
            CommandMenu("Машина") { ModeCommands(store: store) }
        }
        // Из Coherence главного окна не видно, поэтому управление есть и в строке меню.
        MenuBarExtra("Okno", systemImage: "macwindow.on.rectangle") {
            ForEach(store.vms.filter { store.sessions[$0.id] != nil }) { vm in
                if let session = store.sessions[vm.id] { SessionMenu(store: store, vm: vm, session: session) }
            }
            ForEach(store.vms.filter { store.sessions[$0.id] == nil }) { vm in Button("Запустить «\(vm.name)»") { store.start(vm) } }
            Divider()
            Menu("Инструменты") {
                ForEach(ToolBox.all) { tool in
                    switch tool.kind {
                    case .action: Button(tool.name, systemImage: tool.icon) { tools.run(tool) }
                    case .toggle(let key): Toggle(tool.name, isOn: Binding(get: { tools[keyPath: key] }, set: { tools[keyPath: key] = $0 }))
                    default: EmptyView()
                    }
                }
            }
            Divider()
            Button("Завершить Okno") { NSApp.terminate(nil) }
        }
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

private struct SessionMenu: View {
    let store: Store
    let vm: VMConfig
    @ObservedObject var session: Session

    var body: some View {
        Section(vm.name) {
            ForEach(ViewMode.allCases, id: \.self) { mode in
                Button((session.mode == mode ? "✓ " : "") + mode.title) { store.setMode(mode, vm) }
                    .disabled(mode == .coherence && !session.agentConnected)
            }
            if !session.apps.isEmpty {
                Menu("Программы Windows") { ForEach(session.apps) { app in Button(app.name) { store.launch(app, vm) } } }
            }
            if store.state(vm) == .paused { Button("Продолжить") { store.resume(vm) } }
            else { Button("Пауза") { store.pause(vm) } }
            Button("Снимок Windows") { store.screenshot(vm) }
            Button("Завершить работу Windows") { store.shutdown(vm) }
        }
    }
}
