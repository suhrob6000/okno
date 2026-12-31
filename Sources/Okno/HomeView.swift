import SwiftUI
import OknoCore

/// Окно одной машины: главная страница и настройки.
struct DetailView: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    let add: () -> Void
    @Binding var settings: Bool
    @State private var theme = SettingsTheme.general
    @State private var confirmDelete = false
    @State private var confirmForce = false

    private var state: RunState { store.state(vm) }
    private var config: Binding<VMConfig> { Binding(get: { vm }, set: { store.save($0) }) }

    var body: some View {
        Group {
            if settings { SettingsView(vm: config, theme: $theme, locked: state != .off) }
            else { HomeView(vm: vm, backups: store.backups) { theme = $0; settings = true } }
        }
        .navigationTitle(settings ? String(localized: "Настройки «\(vm.name)»") : vm.name)
        .navigationSubtitle(settings ? "" : subtitle)
        .toolbar {
            if settings {
                ToolbarItem(placement: .navigation) { Button("Назад", systemImage: "chevron.left") { settings = false }.keyboardShortcut("[", modifiers: .command) }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    switch state {
                    case .off:
                        Button { store.start(vm) } label: { Label("Включить", systemImage: "play.fill").labelStyle(.titleAndIcon) }.disabled(store.busy != nil || vm.download != nil)
                    case .running:
                        Button { store.pause(vm) } label: { Label("Пауза", systemImage: "pause.fill").labelStyle(.titleAndIcon) }
                        Button { store.shutdown(vm) } label: { Label("Выключить", systemImage: "power").labelStyle(.titleAndIcon) }
                    case .paused:
                        Button { store.resume(vm) } label: { Label("Продолжить", systemImage: "play.fill").labelStyle(.titleAndIcon) }
                    }
                    Button("Настройки", systemImage: "gearshape") { settings = true }.help("Настройки машины")
                    more
                }
            }
        }
        .task(id: state) { await store.loadSnapshots(vm) }
        .onReceive(NotificationCenter.default.publisher(for: .debugSettings)) { note in
            guard let name = note.object as? String else { return }
            settings = name != "home"
            theme = SettingsTheme.allCases.first { "\($0)" == name } ?? theme
        }
        .confirmationDialog("Переместить «\(vm.name)» в Корзину?", isPresented: $confirmDelete) {
            Button("Переместить в Корзину", role: .destructive) { store.delete(vm) }
        }
        .confirmationDialog("Выключить принудительно? Несохранённые данные пропадут.", isPresented: $confirmForce) {
            Button("Выключить", role: .destructive) { store.forceOff(vm) }
        }
    }

    private var subtitle: String {
        guard let session = store.sessions[vm.id], state == .running else { return store.downloadTitle(vm) ?? state.title }
        return session.agentConnected || !vm.isWindows ? state.title : String(localized: "Windows загружается…")
    }

    private var more: some View {
        Menu("Ещё", systemImage: "ellipsis.circle") {
            if let session = store.sessions[vm.id] {
                Button("Снимок экрана", systemImage: "camera") { store.screenshot(vm) }
                Menu("Нажать клавиши", systemImage: "keyboard") { KeysMenu(session: session, windows: vm.isWindows) }
                USBMenu(vm: vm, session: session)
                if vm.isWindows { Button("Освободить место на Mac", systemImage: "sparkles") { session.ask(["t": "trim"]) }.disabled(!session.agentConnected) }
                Divider()
            } else {
                Button("Включить без сохранения изменений") { store.start(vm, discard: true) }.disabled(store.busy != nil || vm.download != nil)
            }
            Button("Создать копию машины") { Task { await store.clone(vm) } }.disabled(state != .off || store.busy != nil)
            Button("Показать файлы в Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.paths(vm).folder]) }
            Button("Добавить машину…", action: add)
            Divider()
            if state != .off { Button("Выключить принудительно…", role: .destructive) { confirmForce = true } }
            Button("Удалить машину…", role: .destructive) { confirmDelete = true }.disabled(state != .off)
        }.help("Ещё")
    }
}

private struct KeysMenu: View {
    let session: Session
    let windows: Bool
    var body: some View {
        Button("Ctrl + Alt + Del") { session.press([0x1d, 0x38, 0xd3]) }
        if windows {
            Button("Диспетчер задач") { session.press([0x1d, 0x2a, 0x01]) }
            Button("Пуск") { session.press([0xdb]) }
            Button("Показать рабочий стол") { session.press([0xdb, 0x20]) }
            Button("Сменить раскладку") { session.press([0x38, 0x2a]) }
            Button("Заблокировать Windows") { session.press([0xdb, 0x26]) }
        } else {
            Button("Обзор приложений") { session.press([0xdb]) }
            Button("Терминал") { session.press([0x1d, 0x38, 0x14]) }
            ForEach([1, 2, 3], id: \.self) { n in Button("Ctrl + Alt + F\(n)") { session.press([0x1d, 0x38, UInt32(0x3a + n)]) } }
        }
    }
}

private struct USBMenu: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    @ObservedObject var session: Session
    @State private var devices: [USBDevice] = []

    var body: some View {
        Menu("Подключить USB", systemImage: "cable.connector") {
            ForEach(devices) { d in
                Toggle(d.name, isOn: Binding(get: { session.usb.contains(d.id) }, set: { store.usb(d, on: $0, vm) }))
            }
            if devices.isEmpty { Text("Подходящих устройств нет") }
            Divider()
            Text("Флешки видны в Windows на диске Z:")
            Text("Сканер в режиме клавиатуры работает и так")
        }
        .onAppear { devices = USBDevice.available() }
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            let new = USBDevice.available()
            if new != devices { devices = new }
        }
    }
}

/// Главная страница: программы, вид, экран. Всё служебное показывается, только когда требует внимания.
struct HomeView: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    @ObservedObject var backups: Backups
    let open: (SettingsTheme) -> Void
    private var state: RunState { store.state(vm) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if vm.download != nil { ScreenFrame(image: nil) { DownloadView(vm: vm) } }
                else {
                    if let session = store.sessions[vm.id] { Problems(session: session, vm: vm) }
                    setup
                    if store.isLocked(vm) { LockedView(vm: vm) }
                    else if vm.isWindows, !vm.installing { ProgramsView(vm: vm) }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(vm.isWindows ? "Как показывать Windows" : "Как показывать").font(.title3.weight(.semibold))
                        if let session = store.sessions[vm.id] {
                            LiveModes(session: session, vm: vm)
                        } else { ModePicker(selection: vm.mode, windows: vm.isWindows) { mode in store.change(vm) { $0.mode = mode } } }
                    }
                    if let session = store.sessions[vm.id] { LiveScreen(session: session, vm: vm) }
                    footer
                }
            }
            .padding(24).frame(maxWidth: 860).frame(maxWidth: .infinity)
        }
    }

    /// Что осталось сделать до конца установки системы.
    @ViewBuilder private var setup: some View {
        if vm.installing, vm.isWindows {
            Notice(icon: "arrow.down.app", text: state == .off ? String(localized: "Windows ещё не установлена. Нажмите «Включить» и пройдите установку.") : String(localized: "Пройдите установку в окне Windows. После первого входа драйверы поставятся сами.")) {
                Button("Windows уже установлена") { store.change(vm) { $0.installing = false } }.disabled(state != .off)
            }
        }
        if !vm.isWindows { LinuxNote(vm: vm, off: state == .off) }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 16) {
            if let job = backups.job, job.vm == vm.id {
                ProgressView(value: job.share).frame(width: 120)
                Text(job.title).lineLimit(1)
                Text(job.share, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                Button("Остановить") { backups.cancel() }.controlSize(.small)
            } else if let (text, late) = backups.status(vm) {
                Button { open(.safety) } label: { Label(text, systemImage: late ? "exclamationmark.triangle.fill" : "checkmark.shield") }
                    .buttonStyle(.plain).foregroundStyle(late ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            } else {
                Button { open(.safety) } label: { Label("Включить резервные копии", systemImage: "externaldrive.badge.plus") }.buttonStyle(.link)
            }
            Spacer()
            if let session = store.sessions[vm.id] { LoadLine(session: session) }
            else {
                Label { Text(store.diskUsage(vm), format: .byteCount(style: .file)) } icon: { Image(systemName: "internaldrive") }
                    .help("Столько диск машины занимает на Mac. Предел: \(vm.diskGB) ГБ")
            }
        }
        .font(.callout).foregroundStyle(.secondary)
    }
}

/// Полоса с сообщением и, если нужно, кнопкой.
struct Notice<Action: View>: View {
    var icon = "exclamationmark.triangle.fill"
    var tint = Color.accentColor
    let text: String
    @ViewBuilder var action: Action
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .padding(12).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Только то, что не работает. Когда всё в порядке, здесь пусто.
struct Problems: View {
    @ObservedObject var session: Session
    let vm: VMConfig
    var body: some View {
        AgentWarning(session: session)
        if let text = session.sharesProblem { Notice(tint: .orange, text: text) {} }
        if session.mode == .coherence, let text = session.coherenceProblem { Notice(tint: .orange, text: text) {} }
        if vm.isWindows, session.clipboardState == .busy { Notice(tint: .orange, text: String(localized: "Буфер обмена занят другой программой.")) {} }
        if let file = session.transfer { HStack { ProgressView().controlSize(.small); Text("Передаю «\(file)»…") } }
    }
}

private struct LockedView: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            Text("Машина защищена")
            Button("Открыть с Touch ID или паролем") { Task { _ = await store.allowed(vm) } }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity).padding(.vertical, 28).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct LiveModes: View {
    @EnvironmentObject var store: Store
    @ObservedObject var session: Session
    let vm: VMConfig
    var body: some View { ModePicker(selection: session.mode, windows: vm.isWindows, coherence: session.agentConnected) { store.setMode($0, vm) } }
}

private struct LiveScreen: View {
    @EnvironmentObject var store: Store
    @ObservedObject var session: Session
    let vm: VMConfig
    var body: some View {
        if !store.isLocked(vm) {
            Button { store.open(vm) } label: {
                ScreenFrame(image: session.preview) {
                    if store.state(vm) == .paused {
                        Color.black.opacity(0.45)
                        Label("Продолжить", systemImage: "play.fill").font(.title2).foregroundStyle(.white)
                    } else if session.preview == nil { ProgressView().controlSize(.large).tint(.white) }
                }
            }
            .buttonStyle(.plain).frame(maxWidth: 420).frame(maxWidth: .infinity)
            .help("Показать экран").accessibilityLabel("Показать экран Windows")
        }
    }
}

private struct LoadLine: View {
    @ObservedObject var session: Session
    var body: some View {
        if let s = session.stats {
            Text("Процессор \(s.cpu) %").monospacedDigit()
            Text("Память \(s.memoryUsed.formatted(.number.precision(.fractionLength(1)))) из \(s.memoryTotal.formatted(.number.precision(.fractionLength(0)))) ГБ").monospacedDigit()
            Text("Диск C: свободно \(s.diskFree.formatted(.number.precision(.fractionLength(0)))) ГБ").monospacedDigit()
        }
    }
}

/// Программы Windows. Работают и у выключенной машины: Windows включится и откроет программу сама.
private struct ProgramsView: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    var body: some View {
        if let session = store.sessions[vm.id] { Watching(session: session, vm: vm) } else { ProgramGrid(vm: vm) }
    }
    /// Список и значки приходят из Windows уже после того, как окно открыто.
    private struct Watching: View {
        @ObservedObject var session: Session
        let vm: VMConfig
        var body: some View { ProgramGrid(vm: vm, count: session.apps.count + session.icons.count) }
    }
}

private struct ProgramGrid: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    var count = 0
    @State private var search = ""
    @State private var all = false
    private static let short = 9

    private var shown: [GuestApp] {
        if !search.isEmpty { return store.apps(vm).filter { $0.name.localizedCaseInsensitiveContains(search) } }
        return all ? store.apps(vm) : store.home(vm, Self.short)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Программы").font(.title3.weight(.semibold))
                Spacer()
                if !store.apps(vm).isEmpty {
                    TextField("Найти программу", text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
                        .onSubmit { if let first = shown.first { store.launch(first, vm) } }
                }
            }
            if shown.isEmpty {
                Text(search.isEmpty ? "Программы появятся здесь, когда Windows включится в первый раз." : "Ничего не нашлось").foregroundStyle(.secondary).padding(.vertical, 12)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 10)], spacing: 10) {
                ForEach(shown) { app in
                    AppTile(app: app, icon: store.icon(app, vm), pinned: store.isFavorite(app, vm)) { store.launch(app, vm) }
                        .contextMenu { ProgramMenu(app: app, vm: vm) }
                }
                if search.isEmpty, all || store.apps(vm).count > Self.short {
                    Button { withAnimation(.snappy(duration: 0.2)) { all.toggle() } } label: {
                        VStack(spacing: 6) {
                            Image(systemName: all ? "chevron.up" : "square.grid.3x3").font(.system(size: 26)).foregroundStyle(.secondary).frame(width: 44, height: 44)
                            Text(all ? "Свернуть" : "Все программы").font(.callout).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                        }.tile()
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ProgramMenu: View {
    @EnvironmentObject var store: Store
    let app: GuestApp
    let vm: VMConfig
    var body: some View {
        Button("Открыть") { store.launch(app, vm) }
        Button(store.isFavorite(app, vm) ? "Не закреплять наверху" : "Закрепить наверху") { store.toggleFavorite(app, vm) }
        Divider()
        // Значок рисует Windows, поэтому она должна работать.
        Button("Добавить в Dock") { Task { await store.pin(app, vm, dock: true) } }.disabled(store.sessions[vm.id]?.agentConnected != true)
        Button("Создать значок на Mac") { Task { await store.pin(app, vm, dock: false) } }.disabled(store.sessions[vm.id]?.agentConnected != true)
    }
}

private extension View {
    func tile(_ on: Bool = false) -> some View {
        frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 6)
            .background(.quaternary.opacity(on ? 0.9 : 0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }
}

private struct AppTile: View {
    let app: GuestApp
    let icon: NSImage?
    let pinned: Bool
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                if let icon { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 44, height: 44) }
                else { Image(systemName: "app.dashed").font(.system(size: 34)).foregroundStyle(.secondary).frame(width: 44, height: 44) }
                Text(app.name).font(.callout).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
            }
            .tile(hover)
            .overlay(alignment: .topTrailing) { if pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).padding(8).accessibilityLabel("Закреплена") } }
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(app.name)
    }
}

struct ModePicker: View {
    let selection: ViewMode
    var windows = true
    var coherence = true
    let select: (ViewMode) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach([ViewMode.coherence, .window, .fullscreen, .picture].filter { windows || $0 != .coherence }, id: \.self) { mode in
                let on = mode == selection
                Button { select(mode) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: mode.icon).font(.title2).frame(height: 24)
                        Text(mode.simple).lineLimit(1).minimumScaleFactor(0.8)
                        Text(mode.note).font(.caption).foregroundStyle(on ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 6)
                    .foregroundStyle(on ? Color.white : .primary)
                    .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.45)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(mode == .coherence && !coherence)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

extension ViewMode {
    var simple: LocalizedStringKey {
        switch self {
        case .coherence: "Вместе с Mac"
        case .window: "В окне"
        case .fullscreen: "На весь экран"
        case .picture: "Маленькое окно"
        }
    }
    var note: LocalizedStringKey {
        switch self {
        case .coherence: "Coherence"
        case .window: "рабочий стол"
        case .fullscreen: "отдельный экран"
        case .picture: "поверх остальных"
        }
    }
}

extension Notification.Name {
    /// Только для проверок: открыть страницу настроек по имени.
    static let debugSettings = Notification.Name("okno.debug.settings")
}
