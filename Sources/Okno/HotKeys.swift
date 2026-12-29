import SwiftUI
import Carbon.HIToolbox
import OknoCore

/// Глобальные сочетания. Разрешения macOS для них не нужны: система сообщает только о наших клавишах.
@MainActor
final class HotKeys: ObservableObject {
    static let shared = HotKeys()
    @Published private(set) var map: HotKeyMap
    @Published private(set) var isOn: Bool
    /// Сочетания, которые macOS не отдала.
    @Published private(set) var busy: Set<HotAction> = []
    private weak var store: Store?
    private var refs: [EventHotKeyRef] = []

    private init() {
        let saved = UserDefaults.standard.data(forKey: "hotKeys").flatMap { try? JSONDecoder().decode(HotKeyMap.self, from: $0) }
        map = saved ?? HotKeyMap()
        // Проверочная сборка не должна отнимать клавиши у обычной.
        isOn = UserDefaults.standard.object(forKey: "hotKeysOn") as? Bool ?? (LauncherApps.scheme == "okno")
    }
    func start(_ store: Store) {
        self.store = store
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            MainActor.assumeIsolated { HotKeys.shared.pressed(Int(id.id)) }
            return noErr
        }, 1, &kind, nil, nil)
        register()
    }
    func set(_ action: HotAction, _ key: HotKey?) { map[action] = key; save() }
    func turn(_ on: Bool) { isOn = on; save() }
    func reset() { map.reset(); save() }
    /// Пока выбирают новое сочетание, старые не должны срабатывать.
    func suspend(_ on: Bool) { on ? clear() : register() }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(map), forKey: "hotKeys")
        UserDefaults.standard.set(isOn, forKey: "hotKeysOn")
        register()
    }
    private func clear() { refs.forEach { UnregisterEventHotKey($0) }; refs = [] }
    private func register() {
        clear()
        busy = []
        guard isOn else { return }
        for (i, action) in HotAction.allCases.enumerated() {
            guard let key = map[action] else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: 0x4F4B4E4F, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { busy.insert(action) }
        }
    }
    private func pressed(_ i: Int) {
        guard let store, HotAction.allCases.indices.contains(i) else { return }
        debugLog("hotkey \(HotAction.allCases[i])")
        store.perform(HotAction.allCases[i])
    }
}

extension Store {
    /// Машина для сочетаний: активная, затем работающая, затем единственная.
    private var hotMachine: VMConfig? {
        vms.first { sessions[$0.id]?.isKey == true } ?? vms.first { state($0) != .off } ?? (vms.count == 1 ? vms.first : nil)
    }
    func perform(_ action: HotAction) {
        if let i = action.app {
            let vm = hotMachine.flatMap { $0.pinned.isEmpty ? nil : $0 } ?? vms.first { !$0.pinned.isEmpty }
            guard let vm, vm.pinned.indices.contains(i) else { NSSound.beep(); return }
            launch(GuestApp(name: vm.pinned[i].name, path: vm.pinned[i].path), vm)
            return
        }
        guard let vm = hotMachine, vm.download == nil else { NSSound.beep(); return }
        if action == .pause {
            switch state(vm) { case .running: pause(vm); case .paused: resume(vm); default: NSSound.beep() }
        } else if NSApp.isActive, sessions[vm.id]?.isKey == true { NSApp.hide(nil) } else {
            NSApp.activate()
            open(vm)
        }
    }
}

struct HotKeysView: View {
    @ObservedObject private var keys = HotKeys.shared
    @ObservedObject var store: Store

    private func title(_ action: HotAction) -> String {
        switch action {
        case .show: return String(localized: "Показать или скрыть машину")
        case .pause: return String(localized: "Пауза и продолжение")
        default:
            let i = action.app!, pinned = store.vms.first { !$0.pinned.isEmpty }?.pinned ?? []
            return pinned.indices.contains(i) ? String(localized: "Открыть «\(pinned[i].name)»") : String(localized: "Закреплённая программа \(i + 1)")
        }
    }
    var body: some View {
        Form {
            Section {
                Toggle("Сочетания работают из любой программы", isOn: Binding { keys.isOn } set: { keys.turn($0) })
                ForEach(HotAction.allCases, id: \.self) { action in
                    LabeledContent {
                        HStack(spacing: 6) {
                            if keys.busy.contains(action) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("Это сочетание занято macOS или другой программой") }
                            KeyRecorder(key: keys.map[action]) { keys.set(action, $0) }.frame(width: 130)
                        }
                    } label: { Text(title(action)) }
                }
                .disabled(!keys.isOn)
            } footer: { Text("Щёлкните по сочетанию и нажмите новое. Delete выключает его, Esc оставляет прежнее.").font(.caption).foregroundStyle(.secondary) }
            Section { Button("Вернуть стандартные") { keys.reset() } }
        }
        .formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
    }
}

/// Кнопка, которая запоминает нажатое сочетание.
private struct KeyRecorder: View {
    let key: HotKey?
    let changed: (HotKey?) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button { monitor == nil ? begin() : end() } label: {
            Text(monitor != nil ? String(localized: "Нажмите клавиши…") : key?.title ?? String(localized: "Выключено")).frame(maxWidth: .infinity)
        }
        .onDisappear(perform: end)
    }
    private func begin() {
        HotKeys.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, event.keyCode == 53 { end(); return nil }                       // Esc
            if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 { end(); changed(nil); return nil }
            var mods: UInt32 = 0
            for (flag, bit) in [(NSEvent.ModifierFlags.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)] where flags.contains(flag) { mods |= UInt32(bit) }
            let new = HotKey(code: UInt32(event.keyCode), modifiers: mods, label: Self.label(event))
            guard new.isAllowed else { NSSound.beep(); return nil }
            end()
            changed(new)
            return nil
        }
    }
    private func end() {
        guard let old = monitor else { return }
        NSEvent.removeMonitor(old)
        monitor = nil
        HotKeys.shared.suspend(false)
    }
    private static func label(_ event: NSEvent) -> String {
        let special: [UInt16: String] = [49: "␣", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5",
                                         97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let name = special[event.keyCode] { return name }
        let text = (event.characters(byApplyingModifiers: []) ?? "").uppercased()
        return text.unicodeScalars.allSatisfy { $0.value > 32 && $0.value < 0xF700 } ? text : ""
    }
}
