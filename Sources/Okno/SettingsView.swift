import OknoCore
import SwiftUI

enum SettingsTheme: CaseIterable, Identifiable {
    case general, screen, files, keyboard, devices, safety, expert
    var id: Self { self }
    var title: String {
        switch self {
        case .general: String(localized: "Основное")
        case .screen: String(localized: "Экран")
        case .files: String(localized: "Файлы и буфер")
        case .keyboard: String(localized: "Клавиатура и трекпад")
        case .devices: String(localized: "Устройства")
        case .safety: String(localized: "Защита и копии")
        case .expert: String(localized: "Для опытных")
        }
    }
    var icon: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .screen: "display"
        case .files: "folder"
        case .keyboard: "keyboard"
        case .devices: "printer"
        case .safety: "lock.shield"
        case .expert: "wrench.adjustable"
        }
    }
    var blocks: [SettingsBlock] { SettingsBlock.allCases.filter { $0.theme == self } }
}

/// Группа настроек. Поиск идёт по названиям внутри группы и по словам, которыми её ищут.
enum SettingsBlock: CaseIterable, Identifiable {
    case machine, launch, resources, space, notices
    case size, coherence, look
    case clipboard, folders, openers, icons
    case keys, layout, trackpad
    case sound, print, installer
    case touch, backup, snapshots
    case graphics, network, ports
    var id: Self { self }

    var theme: SettingsTheme {
        switch self {
        case .machine, .launch, .resources, .space, .notices: .general
        case .size, .coherence, .look: .screen
        case .clipboard, .folders, .openers, .icons: .files
        case .keys, .layout, .trackpad: .keyboard
        case .sound, .print, .installer: .devices
        case .touch, .backup, .snapshots: .safety
        case .graphics, .network, .ports: .expert
        }
    }
    func fits(_ vm: VMConfig) -> Bool {
        switch self {
        case .notices, .coherence, .look, .openers, .layout, .print: vm.isWindows
        case .icons: !vm.pinned.isEmpty
        case .installer: !vm.isWindows
        default: true
        }
    }
    var words: String {
        switch self {
        case .machine: String(localized: "Имя название цвет значок")
        case .launch: String(localized: "Запуск автозапуск вход в Mac включать сама программы открывать закрыть окно пауза автопауза")
        case .resources: String(localized: "Скорость производительность память процессор ядра профиль тормозит")
        case .space: String(localized: "Место на диске размер увеличить")
        case .notices: String(localized: "Уведомления Центр уведомлений")
        case .size: String(localized: "Разрешение масштаб Retina крупнее мельче чёткость")
        case .coherence: String(localized: "Coherence вместе с Mac панель задач мониторы Dock значки")
        case .look: String(localized: "Тёмная светлая тема оформление")
        case .clipboard: String(localized: "Буфер обмена копировать вставить")
        case .folders: String(localized: "Общие папки документы загрузки флешки диск Z")
        case .openers: String(localized: "Открывать файлы Excel Word PDF таблицы ссылки браузер")
        case .icons: String(localized: "Программы Windows на Mac значки Dock")
        case .keys: String(localized: "Клавиша Command Ctrl горячие сочетания")
        case .layout: String(localized: "Раскладка язык клавиатуры русский английский")
        case .trackpad: String(localized: "Трекпад щипок жесты масштаб")
        case .sound: String(localized: "Звук микрофон")
        case .print: String(localized: "Печать принтер")
        case .installer: String(localized: "Установочный диск образ ISO")
        case .touch: String(localized: "Touch ID пароль защита блокировка")
        case .backup: String(localized: "Резервная копия бэкап внешний диск восстановить")
        case .snapshots: String(localized: "Снимки диска вернуться назад")
        case .graphics: String(localized: "Графика видеокарта 3D Metal Vulkan OpenGL игры ускорение")
        case .network: String(localized: "Сеть адрес IP роутер касса")
        case .ports: String(localized: "Порты проброс удалённый рабочий стол RDP SSH")
        }
    }
    func matches(_ query: String) -> Bool { query.split(separator: " ").allSatisfy { (words + " " + theme.title).localizedCaseInsensitiveContains($0) } }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Binding var vm: VMConfig
    @Binding var theme: SettingsTheme
    let locked: Bool
    @State private var query = ""

    private var blocks: [SettingsBlock] {
        let all = query.trimmingCharacters(in: .whitespaces).isEmpty ? theme.blocks : SettingsBlock.allCases.filter { $0.matches(query) }
        return all.filter { $0.fits(vm) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                TextField("Найти настройку", text: $query).textFieldStyle(.roundedBorder).padding(.bottom, 8)
                ForEach(SettingsTheme.allCases) { item in
                    let on = item == theme && query.isEmpty
                    Button { theme = item; query = "" } label: {
                        Label(item.title, systemImage: item.icon).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7).padding(.horizontal, 10)
                            .foregroundStyle(on ? Color.white : .primary)
                            .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).frame(width: 220)
            Divider()
            if blocks.isEmpty { ContentUnavailableView.search(text: query) }
            else {
                Form {
                    if locked, blocks.contains(where: \.needsPowerOff) { Notice(icon: "info.circle", text: String(localized: "Серые настройки меняются, когда машина выключена.")) {}.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                    ForEach(blocks) { block in SettingsBlockView(block: block, vm: $vm, backups: store.backups, locked: locked) }
                }.formStyle(.grouped).id(query.isEmpty ? "\(theme)" : "search")
            }
        }
    }
}

extension SettingsBlock {
    var needsPowerOff: Bool {
        switch self {
        case .resources, .space, .folders, .sound, .installer, .graphics, .network, .ports: true
        default: false
        }
    }
}

private struct SettingsBlockView: View {
    @EnvironmentObject var store: Store
    let block: SettingsBlock
    @Binding var vm: VMConfig
    @ObservedObject var backups: Backups
    let locked: Bool
    @ObservedObject private var login = LoginItem.shared
    @State private var restoring: Snapshot?

    private var sizes: [ScreenSize] {
        let common = [(1280, 720), (1280, 800), (1440, 900), (1600, 1000), (1920, 1080), (1920, 1200), (2560, 1440), (2560, 1600), (3840, 2160), (5120, 2880)].map { ScreenSize(width: $0.0, height: $0.1) }
        guard let own = vm.screenSize, !common.contains(own) else { return common }
        return (common + [own]).sorted { ($0.width, $0.height) < ($1.width, $1.height) }
    }
    private func scale(_ title: LocalizedStringKey, _ value: Binding<Int?>) -> some View {
        Picker(title, selection: value) {
            Text("Автоматически").tag(Int?.none)
            ForEach(VMConfig.scales.filter { $0 <= 300 || $0 == value.wrappedValue }, id: \.self) { Text("\($0) %").tag(Int?.some($0)) }
        }
    }
    private func toggle(_ title: LocalizedStringKey, _ note: LocalizedStringKey, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title); Text(note) }
    }

    var body: some View {
        switch block {
        case .machine:
            Section {
                TextField("Имя", text: $vm.name)
                Picker("Цвет значка", selection: Binding(get: { vm.color ?? 0 }, set: { vm.color = $0 })) {
                    ForEach(MachineIcon.colors.indices, id: \.self) { Text(MachineIcon.colors[$0].name).tag($0) }
                }
            }
        case .launch: launch
        case .resources:
            Section("Скорость") { ResourceFields(vm: $vm) }.disabled(locked)
        case .space:
            Section("Место") {
                LabeledContent("Занято на Mac") { Text(store.diskUsage(vm), format: .byteCount(style: .file)) }
                LabeledContent("Предел диска: \(vm.diskGB) ГБ") {
                    Menu("Увеличить") {
                        ForEach([64, 128, 256, 512, 1024].filter { $0 > vm.diskGB }, id: \.self) { size in
                            Button("До \(size) ГБ") { Task { await store.grow(vm, to: size) } }
                        }
                    }.fixedSize().disabled(locked || store.busy != nil)
                }
                if vm.isWindows {
                    LabeledContent {
                        Button("Освободить") { store.sessions[vm.id]?.ask(["t": "trim"]) }.disabled(store.sessions[vm.id]?.agentConnected != true)
                    } label: { Text("Освободить место на Mac"); Text("Возвращает место, которое Windows больше не занимает. Windows должна работать и попросит подтверждение.") }
                }
            }
        case .notices:
            Section { toggle("Уведомления Windows", "Показывать их в Центре уведомлений Mac", $vm.notifications) }

        case .size:
            Section {
                Picker("Разрешение", selection: $vm.screenSize) {
                    Text("По размеру окна").tag(ScreenSize?.none)
                    ForEach(sizes, id: \.self) { Text(verbatim: "\($0.width) × \($0.height)").tag(ScreenSize?.some($0)) }
                }
                if vm.isWindows { scale("Размер текста и значков", $vm.screenScale); scale("То же в режиме «Вместе с Mac»", $vm.coherenceScale) }
                toggle("Полная чёткость Retina", "Картинка резче, но видеокарте больше работы", $vm.retina)
            } footer: {
                if vm.isWindows { Text("Если сменить разрешение или масштаб в самой Windows, Okno их запомнит.").explains() }
            }
        case .coherence:
            Section("Режим «Вместе с Mac»") {
                Toggle("Показывать панель задач Windows", isOn: $vm.showTaskbar)
                Toggle("Окна Windows на всех мониторах", isOn: $vm.usesAllScreens)
                Toggle("Значки открытых программ в Dock и ⌘Tab", isOn: $vm.showsDockIcons)
            }
        case .look:
            Section { Toggle("Светлая и тёмная тема, как на Mac", isOn: $vm.followsTheme) }

        case .clipboard:
            Section {
                if vm.isWindows {
                    Picker(selection: $vm.clipboardMode) { ForEach(ClipboardMode.allCases, id: \.self) { Text($0.title).tag($0) } } label: {
                        Text("Общий буфер обмена"); Text("Скопировали на Mac, вставили в Windows, и наоборот")
                    }
                } else { Toggle("Общий буфер обмена: текст и картинки", isOn: $vm.clipboard) }
            }
        case .folders:
            SharedFoldersSection(vm: $vm).disabled(locked)
            if vm.isWindows { Section { Toggle("Показывать флешки в Windows", isOn: $vm.sharesVolumes) } }
        case .openers: OpenersSection(vm: $vm, session: store.sessions[vm.id])
        case .icons:
            Section("Программы Windows на Mac") {
                ForEach(vm.pinned) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Button("Показать в Finder") { if let url = LauncherApps.location(app) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                        Button("Убрать") { store.unpin(app, vm) }
                    }
                }
            }

        case .keys:
            Section {
                toggle("Клавиша ⌘ работает как Ctrl", "⌘C, ⌘V и ⌘S действуют в Windows, как на Mac", $vm.commandIsControl)
                LabeledContent("Сочетания клавиш Okno") { SettingsLink { Text("Изменить…") } }
            }
        case .layout:
            Section {
                toggle("Общий язык клавиатуры", "Переключили на Mac, переключилось и в Windows", $vm.followsLayout)
                Toggle("Свой язык у каждой программы Windows", isOn: $vm.layoutPerApp).disabled(!vm.followsLayout)
            }
        case .trackpad:
            Section { toggle("Масштаб щипком", "В программах, где масштаб меняет Ctrl с колесом мыши", $vm.pinchZooms) }

        case .sound:
            Section {
                Toggle("Звук", isOn: $vm.sound)
                Toggle("Микрофон", isOn: $vm.microphone).disabled(!vm.sound)
            }.disabled(locked)
        case .print:
            Section { toggle("Печатать сразу", "Без окна печати, на принтер Mac по умолчанию", $vm.printsDirectly) }
        case .installer:
            Section {
                Toggle("Подключать установочный диск", isOn: $vm.installing)
                if vm.installing { FileField(title: String(localized: "Образ ISO для ARM64"), path: $vm.windowsISO) }
            }.disabled(locked)

        case .touch:
            Section {
                Toggle(isOn: Binding(get: { vm.needsAuth }, set: { store.setProtection($0, vm) })) {
                    Text("Спрашивать Touch ID или пароль Mac"); Text("При запуске и когда снова открываете закрытое окно. Диск машины при этом не шифруется.")
                }
            }
        case .backup: BackupSection(vm: $vm, backups: backups)
        case .snapshots: snapshots

        case .graphics: graphics
        case .network:
            Section {
                Toggle("Отдельный адрес в локальной сети", isOn: $vm.bridged)
            } header: { Text("Сеть") } footer: {
                Text("Windows получит свой адрес от роутера, и кассы и другие компьютеры смогут к ней подключаться. При каждом запуске Windows macOS спросит пароль администратора. Чтобы открыть один порт, хватит проброса ниже: пароль для него не нужен.").explains()
            }.disabled(locked)
        case .ports:
            Section {
                ForEach($vm.forwards) { $port in
                    HStack {
                        TextField("Mac", value: $port.host, format: .number.grouping(.never))
                        TextField(vm.isWindows ? "Windows" : "Linux", value: $port.guest, format: .number.grouping(.never))
                        Toggle("Для всей сети", isOn: $port.lan).toggleStyle(.checkbox)
                        Button("Убрать", systemImage: "minus.circle") { vm.forwards.removeAll { $0.id == port.id } }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                Button("Добавить порт") { vm.forwards.append(vm.isWindows ? PortForward(host: 3390, guest: 3389) : PortForward(host: 2222, guest: 22)) }
            } header: { Text("Проброс портов") } footer: {
                Text("Программы на Mac смогут подключаться к программам внутри машины, например к удалённому рабочему столу.").explains()
            }.disabled(locked)
        }
    }

    @ViewBuilder private var launch: some View {
        Section {
            Toggle(isOn: Binding(get: { login.on }, set: { login.set($0) { store.error = $0 } })) { Text("Открывать Okno при входе в Mac"); if let note = login.note { Text(note) } }
            Toggle("Включать эту машину вместе с Okno", isOn: $vm.startsWithApp)
            if vm.isWindows, vm.startsWithApp {
                ForEach(vm.startApps ?? []) { app in
                    LabeledContent {
                        Button("Убрать", systemImage: "minus.circle") { store.toggleStart(GuestApp(name: app.name, path: app.path), vm) }.labelStyle(.iconOnly).buttonStyle(.plain)
                    } label: { Label { Text(app.name) } icon: { if let icon = store.icon(GuestApp(name: app.name, path: app.path), vm) { Image(nsImage: icon).resizable().frame(width: 18, height: 18) } } }
                }
                Menu("Открывать программу…") {
                    ForEach(store.apps(vm).filter { app in !(vm.startApps ?? []).contains { $0.path == app.path } }) { app in Button(app.name) { store.toggleStart(app, vm) } }
                }.fixedSize().disabled(store.apps(vm).isEmpty)
            }
        } header: { Text("Запуск") } footer: {
            if vm.isWindows, vm.startsWithApp { Text("Выбранные программы откроются сами отдельными окнами, без рабочего стола Windows.").explains() }
        }
        Section {
            Picker("Когда закрывают окно", selection: $vm.onClose) { ForEach(CloseAction.allCases, id: \.self) { Text($0.title).tag($0) } }
            if vm.isWindows { Picker("Пауза, когда Windows не пользуются", selection: $vm.pauseAfter) {
                Text("Никогда").tag(0)
                ForEach([5, 15, 30, 60], id: \.self) { Text("Через \($0) мин").tag($0) }
            } }
        }
    }

    private var graphics: some View {
        Section {
            Toggle("Ускорение 3D через Metal", isOn: $vm.accelerated)
            if vm.isWindows, Engine3D.bundled?.graphics != nil {
                Toggle("Vulkan и OpenGL для программ Windows", isOn: $vm.vulkan).disabled(!vm.accelerated)
            }
            if vm.isWindows { Picker("Видеокарта", selection: $vm.display) {
                Text("Базовая, без драйверов").tag(DisplayDevice.basic)
                Text("virtio-gpu, нужен драйвер").tag(DisplayDevice.virtio)
            } }
        } header: { Text("Графика") } footer: {
            Text(!vm.isWindows ? "Рабочий стол рисует видеокарта Mac. Если картинка ломается, выключите ускорение." : "Windows рисует видеокартой Mac. Драйвер ещё считается экспериментальным: если картинка ломается, выключите ускорение. При следующем запуске Windows вернёт прежний драйвер и один раз перезагрузится.").explains()
        }.disabled(locked || (vm.installing && vm.isWindows) || Engine3D.bundled == nil)
    }

    @ViewBuilder private var snapshots: some View {
        Section {
            ForEach(store.snapshots[vm.id] ?? []) { snap in
                HStack {
                    VStack(alignment: .leading) {
                        Text(snap.name)
                        Text(Date(timeIntervalSince1970: snap.date), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Вернуться") { restoring = snap }.disabled(locked)
                    Button("Удалить", role: .destructive) { Task { await store.snapshot("-d", snap.name, vm) } }
                }
            }
            Button("Сделать снимок") { Task { await store.snapshot("-c", Store.stamp(), vm) } }
            Picker("Каждый день", selection: $vm.dailySnapshots) {
                Text("Не делать").tag(0)
                ForEach([3, 7, 14], id: \.self) { Text("Хранить последние \($0)").tag($0) }
            }
        } header: { Text("Снимки диска") } footer: {
            Text(locked ? "Вернуться к снимку можно, когда машина выключена. Снимок работающей Windows сохраняет диск, но не открытые программы." : "Снимок возвращает диск на момент съёмки. Он лежит в том же файле, что и машина, поэтому резервную копию не заменяет.").explains()
        }
        .disabled(store.busy != nil)
        .confirmationDialog("Вернуться к снимку? Всё, что изменилось после него, пропадёт.",
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { snap in
            Button("Вернуться", role: .destructive) { Task { await store.snapshot("-a", snap.name, vm) } }
        }
    }
}

private struct BackupSection: View {
    @Binding var vm: VMConfig
    @ObservedObject var backups: Backups
    @State private var picking = false
    @State private var choosing = false
    @State private var restoring: BackupCopy?

    private var plan: Binding<BackupPlan>? { vm.backup.map { plan in Binding(get: { vm.backup ?? plan }, set: { vm.backup = $0 }) } }

    var body: some View {
        Section {
            if let plan {
                LabeledContent("Куда") {
                    HStack {
                        Text((plan.wrappedValue.folder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button("Изменить…") { picking = true }
                    }
                }
                Picker("Как часто", selection: plan.days) {
                    Text("Каждый день").tag(1); Text("Раз в неделю").tag(7); Text("Раз в месяц").tag(30); Text("Только вручную").tag(0)
                }
                Picker("Хранить копий", selection: plan.keep) { ForEach([1, 2, 3, 5, 10], id: \.self) { Text(verbatim: "\($0)").tag($0) } }
                if let problem = backups.problems[vm.id] { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                else if !Backup.isAvailable(plan.wrappedValue) { Label("Диск с этой папкой не подключён", systemImage: "externaldrive.badge.xmark").foregroundStyle(.orange) }
                ForEach(backups.copies[vm.id] ?? []) { copy in
                    LabeledContent {
                        Text(copy.size, format: .byteCount(style: .file))
                        Button("Восстановить…") { restoring = copy }.disabled(backups.job != nil)
                    } label: { Text(copy.date, format: .dateTime.day().month(.wide).year().hour().minute()) }
                }
                if let job = backups.job {
                    HStack { ProgressView(value: job.share) { Text(job.title) }; Button("Остановить") { backups.cancel() } }
                } else {
                    HStack {
                        Button("Сделать копию сейчас") { backups.create(vm) }.disabled(!Backup.isAvailable(plan.wrappedValue))
                        Spacer()
                        Button("Выключить копии") { vm.backup = nil }
                    }
                }
            } else { Button("Выбрать диск или папку…") { picking = true } }
            Button("Восстановить из другой папки…") { choosing = true }.disabled(backups.job != nil)
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { if let url = try? $0.get() { backups.restore(from: url) } }
        } header: { Text("Резервные копии") } footer: {
            Text("Машина целиком копируется на другой диск или в сетевую папку. Работать в это время можно. Копия содержит всё, что есть в машине, и не зашифрована: храните диск там, где ему можно доверять. Выключение копий уже сделанные не удаляет.").explains()
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) {
            guard let url = try? $0.get() else { return }
            var plan = vm.backup ?? BackupPlan(folder: url.path)
            plan.folder = url.path
            vm.backup = plan
            backups.reload(vm)
        }
        .onAppear { backups.reload(vm) }
        .confirmationDialog("Восстановить машину из копии?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { copy in
            Button("Восстановить") { backups.restore(copy, of: vm) }
        } message: { _ in Text("Появится новая машина. Нынешняя останется как есть. Включать их нужно по очереди.") }
    }
}

extension Text {
    /// Пояснение под разделом. Без этого macOS прижимает длинные строки вправо.
    func explains() -> some View { foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
}
