import AppKit

// «Пуск» в Dock, пока включён Coherence. Щелчок открывает меню «Пуск» Windows, правая кнопка — программы.
// Запускает и закрывает его Okno; описание машины лежит в файле, путь к нему приходит аргументом.
struct Machine: Codable { var address: String, owner: Int32, apps: [String] }

final class Start: NSObject, NSApplicationDelegate {
    let file: URL
    var watch: DispatchSourceProcess?
    init(_ file: URL) { self.file = file }
    var machine: Machine? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Machine.self, from: $0) } }

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let machine, kill(machine.owner, 0) == 0 else { NSApp.terminate(nil); return }
        // Okno закрылось — значок больше ни к чему.
        let watch = DispatchSource.makeProcessSource(identifier: machine.owner, eventMask: .exit, queue: .main)
        watch.setEventHandler { NSApp.terminate(nil) }
        watch.resume()
        self.watch = watch
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { send("menu"); return false }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let programs = NSMenu()
        // «(Mac)» — ярлыки, которые оставил в Windows Parallels: без него они ничего не открывают.
        for (i, name) in (machine?.apps ?? []).enumerated() where !name.hasSuffix("(Mac)") { add(name, String(i), to: programs) }
        if programs.numberOfItems > 0 {
            let item = NSMenuItem(title: "Программы Windows", action: nil, keyEquivalent: "")
            item.submenu = programs
            menu.addItem(item)
            menu.addItem(.separator())
        }
        add("Меню «Пуск»", "menu", to: menu)
        add("Проводник", "explorer", to: menu)
        add("Параметры Windows", "settings", to: menu)
        add("Диспетчер задач", "tasks", to: menu)
        menu.addItem(.separator())
        add("Выйти из Coherence", "leave", to: menu)
        return menu
    }
    private func add(_ title: String, _ command: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(choose), keyEquivalent: "")
        item.target = self
        item.representedObject = command
        menu.addItem(item)
    }
    @objc private func choose(_ item: NSMenuItem) { if let command = item.representedObject as? String { send(command) } }
    private func send(_ command: String) {
        if let machine, let url = URL(string: machine.address + command) { NSWorkspace.shared.open(url) }
    }
}

if CommandLine.arguments.count > 1 {
    let delegate = Start(URL(fileURLWithPath: CommandLine.arguments[1]))
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.run()
}
