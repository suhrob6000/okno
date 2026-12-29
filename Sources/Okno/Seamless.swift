import AppKit
import Carbon.HIToolbox
import OknoCore

/// Язык ввода Mac. Меняется у всей macOS, поэтому Okno трогает его, только пока человек в окне Windows.
@MainActor
final class InputLanguage {
    static let shared = InputLanguage()
    private var last: [String: TISInputSource] = [:]
    /// Кто сейчас слушает: при переходе между двумя машинами вторая входит раньше, чем выходит первая.
    weak var listener: Seamless?

    private init() {
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let id = Self.shared.current { Self.shared.listener?.macChanged(id) } }
        }
    }

    private static func language(_ source: TISInputSource) -> String? {
        guard let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
        let list = Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String]
        return list?.first.map(KeyboardLanguage.short)
    }
    /// Двухбуквенный код языка, например ru.
    var current: String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let id = Self.language(source) else { return nil }
        last[id] = source   // у языка может быть несколько раскладок: вернёмся к той, что была
        return id
    }
    func select(_ id: String) {
        guard id != current else { return }
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!, kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        let all = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        guard let source = last[id] ?? all.first(where: { Self.language($0) == id }) else { return }
        TISSelectInputSource(source)
    }
}

/// Тема и раскладка одной машины следуют за Mac.
@MainActor
final class Seamless {
    private let tell: ([String: Any]) -> Void
    private let inWindows: () -> Bool
    private var vm: VMConfig
    private var theme: NSKeyValueObservation?
    private var inside = false, outside: String?
    private var observers: [NSObjectProtocol] = []

    init(vm: VMConfig, inWindows: @escaping () -> Bool, tell: @escaping ([String: Any]) -> Void) {
        (self.vm, self.inWindows, self.tell) = (vm, inWindows, tell)
        theme = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.sendTheme() } } }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Между соседними окнами Windows ключевого окна на миг нет.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow() } }
            })
        }
    }
    func stop() { leave(); theme = nil; observers.forEach(NotificationCenter.default.removeObserver); observers = [] }

    func apply(_ vm: VMConfig) {
        let old = self.vm
        self.vm = vm
        if vm.followsTheme != old.followsTheme { sendTheme() }
        if vm.followsLayout != old.followsLayout || vm.layoutPerApp != old.layoutPerApp { sendLayout() }
    }
    /// Агент подключился.
    func start() { sendTheme(); inside = false; sendLayout(); follow() }

    private func sendTheme() {
        guard vm.followsTheme else { return }
        tell(["t": "theme", "dark": NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua])
    }
    private func sendLayout() {
        tell(["t": "layout", "on": vm.followsLayout, "apps": vm.layoutPerApp])
        if vm.followsLayout, let id = InputLanguage.shared.current { tell(["t": "lang", "id": id, "enter": true]) }
    }
    /// Человек перешёл в окно Windows или вышел из него.
    private func follow() {
        let now = NSApp.isActive && inWindows()
        guard now != inside else { return }
        if now { enter() } else { leave() }
    }
    private func enter() {
        inside = true
        guard vm.followsLayout, let id = InputLanguage.shared.current else { return }
        outside = id
        KeyGate.shared.close()
        InputLanguage.shared.listener = self
        tell(["t": "lang", "id": id, "enter": true])
    }
    private func leave() {
        guard inside else { return }
        inside = false
        guard InputLanguage.shared.listener === self else { return }
        InputLanguage.shared.listener = nil
        // Своя раскладка программы Windows не должна остаться у программ Mac.
        if vm.followsLayout, vm.layoutPerApp, let outside { InputLanguage.shared.select(outside) }
    }
    fileprivate func macChanged(_ id: String) {
        guard inside, vm.followsLayout else { return }
        if id == expected { expected = nil; return }
        expected = nil
        KeyGate.shared.close()
        tell(["t": "lang", "id": id])
    }
    private var expected: String?
    /// Язык сменился в Windows.
    func windowsChanged(_ id: String) {
        guard inside, vm.followsLayout, id != InputLanguage.shared.current else { return }
        expected = id
        InputLanguage.shared.select(id)
    }
}
