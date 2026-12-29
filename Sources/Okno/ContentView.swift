import SwiftUI
import OknoCore

struct ContentView: View {
    enum Item: Hashable { case vm(UUID), tools }
    @EnvironmentObject var store: Store
    @State private var selection: Item?
    @State private var creating = false
    @State private var importing = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Машины") {
                    ForEach(store.vms) { vm in
                        HStack(spacing: 10) {
                            MachineIcon(vm: vm, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vm.name).lineLimit(1)
                                HStack(spacing: 5) {
                                    Circle().fill(vm.download == nil ? store.state(vm).color : .blue).frame(width: 7, height: 7)
                                    Text(store.downloadTitle(vm) ?? store.state(vm).title).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(Item.vm(vm.id))
                        .contextMenu { MachineMenu(vm: vm) }
                    }
                }
                Section("Mac") { Label("Инструменты", systemImage: "wrench.and.screwdriver").tag(Item.tools) }
            }
            .onAppear { selection = selection ?? store.vms.first.map { .vm($0.id) } }
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
            .toolbar {
                Menu("Добавить", systemImage: "plus") {
                    Button("Установить систему…") { creating = true }
                    Button("Импортировать из Parallels, VMware, VirtualBox…") { importing = true }
                }
                .disabled(store.qemu == nil || store.busy != nil)
            }
            .safeAreaInset(edge: .bottom) {
                if let busy = store.busy, !creating {
                    HStack { ProgressView().controlSize(.small); Text(busy).font(.callout) }.padding(12)
                }
            }
        } detail: {
            switch selection {
            case .tools: ToolsView()
            case .vm(let id) where store.qemu != nil && store.vms.contains { $0.id == id }:
                DetailView(vm: store.vms.first { $0.id == id }!).id(id)
            default:
                if store.qemu == nil { EngineMissingView() } else {
                    ContentUnavailableView {
                        Label("Нет выбранной машины", systemImage: "macwindow")
                    } description: {
                        Text("Установите Windows, Ubuntu или Debian или перенесите готовую из другой программы.")
                    } actions: {
                        Button("Установить систему") { creating = true }.buttonStyle(.borderedProminent)
                        Button("Импортировать") { importing = true }
                    }
                }
            }
        }
        .sheet(isPresented: $creating) { CreateView { selection = .vm($0) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .folder, .package]) {
            if case .success(let url) = $0 { Task { if let id = await store.importMachine(url) { selection = .vm(id) } } }
        }
        .alert("Ошибка", isPresented: Binding(get: { store.error != nil && !creating }, set: { if !$0 { store.error = nil } })) {
            Button("OK") {}
        } message: { Text(store.error ?? "") }
    }
}

/// Значок машины: цвет выбирают в настройках.
struct MachineIcon: View {
    static let colors: [(name: String, value: Color)] = [(String(localized: "Синий"), .blue), (String(localized: "Бирюзовый"), .teal), (String(localized: "Зелёный"), .green), (String(localized: "Оранжевый"), .orange), (String(localized: "Красный"), .red), (String(localized: "Розовый"), .pink), (String(localized: "Фиолетовый"), .purple), (String(localized: "Серый"), .gray)]
    let vm: VMConfig
    let size: CGFloat
    private var color: Color { Self.colors[min(max(vm.color ?? 0, 0), Self.colors.count - 1)].value }

    var body: some View {
        Image(systemName: vm.isWindows ? "macwindow" : "terminal.fill").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

struct MachineMenu: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    var body: some View {
        let state = store.state(vm)
        Button(state == .off ? "Запустить" : "Показать экран") { store.open(vm) }
        if state == .off { Button("Запустить без сохранения изменений") { store.start(vm, discard: true) } }
        if state == .running { Button("Пауза") { store.pause(vm) }; Button("Завершить работу") { store.shutdown(vm) } }
        Divider()
        Button("Создать копию") { Task { await store.clone(vm) } }.disabled(state != .off || store.busy != nil)
        Button("Показать файлы в Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.paths(vm).folder]) }
    }
}

extension RunState {
    var title: String {
        switch self {
        case .off: String(localized: "Выключена")
        case .running: String(localized: "Работает")
        case .paused: String(localized: "На паузе")
        }
    }
    var color: Color {
        switch self {
        case .off: .secondary.opacity(0.5)
        case .running: .green
        case .paused: .orange
        }
    }
}

struct EngineMissingView: View {
    @EnvironmentObject var store: Store
    private let command = "brew install qemu"

    var body: some View {
        ContentUnavailableView {
            Label("Не найден QEMU", systemImage: "shippingbox")
        } description: {
            Text("В этой копии Okno нет движка. Скачайте Okno заново или установите QEMU через Homebrew:")
            Text(command).font(.body.monospaced()).textSelection(.enabled)
        } actions: {
            Button("Скопировать команду") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            Button("Проверить снова") { store.qemu = QEMU.locate() }.buttonStyle(.borderedProminent)
        }
    }
}

struct ResourceFields: View {
    @Binding var vm: VMConfig

    var body: some View {
        Picker("Профиль", selection: Binding(get: { vm.profile }, set: { Host.apply($0, to: &vm) })) {
            ForEach(Profile.allCases, id: \.self) { p in
                if let r = p.resources(Host.resources), p != .auto { Text("\(p.title): ядер \(r.cpus), \(r.memoryGB) ГБ").tag(p) } else { Text(p.title).tag(p) }
            }
        }
        if vm.profile == .auto { Text("Okno начинает с подходящих этому Mac значений и меняет их к следующему запуску по нагрузке.").font(.callout).foregroundStyle(.secondary) }
        // Не больше 8 ядер: предел контроллера прерываний GICv2 в QEMU.
        Stepper("Процессор: ядер \(vm.cpus) из \(Host.totalCores)", value: manual(\.cpus), in: 2...max(2, min(8, Host.totalCores)))
        Stepper("Память: \(vm.memoryGB) ГБ из \(Host.memoryGB)", value: manual(\.memoryGB), in: 4...max(4, Host.memoryGB - 4))
    }

    private func manual(_ key: WritableKeyPath<VMConfig, Int>) -> Binding<Int> {
        Binding(get: { vm[keyPath: key] }, set: { vm[keyPath: key] = $0; vm.profile = .custom })
    }
}

struct FileField: View {
    let title: String
    @Binding var path: String?
    @State private var picking = false

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(path.map { ($0 as NSString).lastPathComponent } ?? String(localized: "Не выбран"))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if path != nil {
                    Button("Убрать", systemImage: "xmark.circle.fill") { path = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
                Button("Выбрать…") { picking = true }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.diskImage, .init(filenameExtension: "iso")!]) {
            if case .success(let url) = $0 { path = url.path }
        }
    }
}

struct CreateView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let created: (UUID) -> Void
    @State private var vm: VMConfig = {
        var vm = VMConfig(name: "Windows 11", cpus: 4, memoryGB: 6, diskGB: 64, windowsISO: nil, driversISO: nil)
        Host.apply(.auto, to: &vm)
        if VMConfig.validAccount(NSUserName()) { vm.account = NSUserName() }
        return vm
    }()
    @State private var ownImage = false
    @State private var password = ""
    @State private var repeated = ""
    private var passwordOK: Bool { !vm.isWindows || (vm.account ?? "").isEmpty || (password == repeated && SetupPassword.valid(password)) }
    @State private var language = WindowsLanguage.current
    private var accountOK: Bool { !vm.isWindows || VMConfig.validAccount(vm.account ?? "") }
    private var needsFile: Bool { ownImage || vm.system == .other }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(GuestSystem.allCases, id: \.self) { system in
                    let on = vm.system == system
                    Button { choose(system) } label: {
                        VStack(spacing: 8) {
                            SystemIcon(system: system, size: 34)
                            Text(system.name).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 6)
                        .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding([.top, .horizontal], 20)
            Form {
                Section {
                    if vm.system != .other {
                        Picker("Образ", selection: $ownImage) {
                            Text("Скачать официальный").tag(false)
                            Text("Свой файл").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    if needsFile { FileField(title: String(localized: "Образ ISO для ARM64"), path: $vm.windowsISO) }
                    else if vm.isWindows {
                        Picker("Язык Windows", selection: $language) { ForEach(WindowsLanguage.all, id: \.self) { Text(WindowsLanguage.name($0)).tag($0) } }
                    }
                    if vm.isWindows, !ownImage {
                        Picker("Редакция", selection: $vm.edition) {
                            Text("Выберу в установщике").tag(WindowsEdition?.none)
                            ForEach(WindowsEdition.allCases, id: \.self) { Text($0.name).tag(WindowsEdition?.some($0)) }
                        }
                    }
                } footer: { Text(imageNote).foregroundStyle(.secondary) }
                Section("Машина") {
                    TextField("Имя", text: $vm.name)
                    ResourceFields(vm: $vm)
                    Stepper("Диск: до \(vm.diskGB) ГБ", value: $vm.diskGB, in: vm.system.minimumDisk...512, step: 8)
                }
                if vm.isWindows {
                    Section("Вход в Windows") {
                        TextField("Имя пользователя", text: Binding(get: { vm.account ?? "" }, set: { vm.account = $0 }))
                        Text(accountOK ? "Windows создаст местную учётную запись. Аккаунт Microsoft можно добавить потом в её «Параметрах». Если оставить поле пустым, вход спросит мастер Windows, но в Windows Pro он может принять только рабочий аккаунт."
                                       : "До 20 знаков, без \" / \\ [ ] : ; | = , + * ? < > @ %").font(.callout).foregroundStyle(accountOK ? Color.secondary : .red)
                        if vm.account?.isEmpty == false {
                            SecureField("Пароль, если нужен", text: $password)
                            if !password.isEmpty { SecureField("Пароль ещё раз", text: $repeated) }
                            Text(password.isEmpty ? "Без пароля Windows входит сама." : passwordOK ? "Windows будет спрашивать этот пароль при каждом входе. Okno хранит его только до конца установки, а потом удаляет. На экране входа проверьте раскладку: её название внизу справа."
                                 : "Пароли не совпадают или пароль начинается либо заканчивается пробелом.").font(.callout).foregroundStyle(passwordOK ? Color.secondary : .red)
                        }
                    }
                }
                if let error = store.error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                if let busy = store.busy { ProgressView().controlSize(.small); Text(busy) }
                Spacer()
                Button("Отмена", role: .cancel) { store.error = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button(needsFile ? "Создать" : "Скачать и установить") {
                    store.error = nil
                    var new = vm
                    if needsFile { new.download = nil; new.edition = nil } else { new.windowsISO = nil; new.download = vm.isWindows ? language : "" }
                    Task { if await store.create(new, password: password) { created(new.id); dismiss() } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled((needsFile && vm.windowsISO == nil) || !accountOK || !passwordOK || vm.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(store.busy != nil)
            .padding()
        }
        .frame(width: 580, height: 700)
    }

    private var imageNote: LocalizedStringKey {
        switch vm.system {
        case _ where ownImage && vm.isWindows: "Нужен образ Windows 11 для ARM64. Драйверы Okno поставит сам."
        case .windows: "Okno скачает Windows 11 с серверов Microsoft, около 4,5 ГБ. Лицензию вы примете в установщике; ключ или цифровая лицензия нужны свои."
        case .ubuntu where !ownImage: "Свежая Ubuntu Desktop с долгой поддержкой, около 4 ГБ, с сервера Canonical."
        case .debian where !ownImage: "Свежий Debian с сервера проекта, около 0,8 ГБ. Остальное установщик докачает сам."
        case .ubuntu, .debian: "Нужен образ для ARM64 (arm64, aarch64)."
        case .other: "Любая система для ARM64 с загрузкой UEFI. Так можно поставить и Android: официального готового образа для виртуальных машин нет, его собирают самостоятельно или берут у сторонних авторов на свой риск."
        }
    }

    private func choose(_ system: GuestSystem) {
        if vm.name == vm.system.name { vm.name = system.name }
        vm.system = system
        vm.windowsISO = nil
        vm.diskGB = system.isWindows ? 64 : 40
        vm.memoryGB = system.isWindows ? vm.memoryGB : min(vm.memoryGB, 4)
        if system.isWindows { Host.apply(vm.profile == .custom ? .auto : vm.profile, to: &vm) } else { vm.profile = .custom }
    }
}

enum WindowsLanguage {
    /// Языки, на которых Microsoft выпускает Windows 11.
    static let all = ["ar-sa", "bg-bg", "cs-cz", "da-dk", "de-de", "el-gr", "en-gb", "en-us", "es-es", "es-mx", "et-ee", "fi-fi", "fr-ca", "fr-fr", "he-il", "hr-hr", "hu-hu", "it-it",
                      "ja-jp", "ko-kr", "lt-lt", "lv-lv", "nb-no", "nl-nl", "pl-pl", "pt-br", "pt-pt", "ro-ro", "ru-ru", "sk-sk", "sl-si", "sr-latn-rs", "sv-se", "th-th", "tr-tr", "uk-ua", "zh-cn", "zh-tw"]
    static var current: String {
        for id in Locale.preferredLanguages {
            let full = id.lowercased(), short = full.split(separator: "-")[0]
            if all.contains(full) { return full }
            if short == "en" { return "en-us" }
            if let near = all.first(where: { $0.hasPrefix(short + "-") }) { return near }
        }
        return "en-us"
    }
    static func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code)?.localizedCapitalized ?? code }
}

struct SystemIcon: View {
    let system: GuestSystem
    let size: CGFloat
    private var look: (icon: String, color: Color) {
        switch system {
        case .windows: ("macwindow", .blue)
        case .ubuntu: ("circle.hexagongrid.fill", .orange)
        case .debian: ("hurricane", .pink)
        case .other: ("opticaldisc", .gray)
        }
    }
    var body: some View {
        Image(systemName: look.icon).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(look.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// Что сделать один раз внутри Linux, чтобы заработали папки Mac и буфер обмена.
struct LinuxNote: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    let off: Bool
    private let command = "sudo mount -L OKNO /mnt && sudo sh /mnt/setup.sh"   // сам диск открывается не во всех системах
    var body: some View {
        if vm.installing {
            HStack {
                Text("Пройдите установку в окне машины. Когда система попросит вынуть диск, просто нажмите Enter.").foregroundStyle(.secondary)
                    + Text(verbatim: vm.system == .debian ? " " + String(localized: "Пароль root оставьте пустым, иначе ваш пользователь не сможет управлять системой.") : "").foregroundStyle(.secondary)
                Spacer()
                Button("Система уже установлена") { var new = vm; new.installing = false; store.save(new) }.disabled(!off)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Папки Mac и общий буфер обмена").font(.title3.weight(.semibold))
                Text("Один раз выполните в терминале Linux:").foregroundStyle(.secondary)
                HStack {
                    Text(command).font(.body.monospaced()).textSelection(.enabled)
                    Button("Скопировать", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }.labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
        }
    }
}

/// Ход загрузки образа вместо кнопки запуска.
struct DownloadView: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    var body: some View {
        let d = store.downloads[vm.id]
        VStack(spacing: 14) {
            SystemIcon(system: vm.system, size: 76).shadow(radius: 12, y: 4)
            if let d, d.error == nil {
                Text(d.text).font(.title2.weight(.semibold))
                if d.total > 0 {
                    ProgressView(value: min(Double(d.done), Double(d.total)), total: Double(d.total)).frame(width: 360).tint(.white)
                    Text(detail(d)).monospacedDigit().opacity(0.8)
                } else { ProgressView().controlSize(.small).tint(.white) }
                Button("Остановить") { store.stopDownload(vm) }
            } else {
                Text(d?.error ?? String(localized: "Загрузка остановлена")).multilineTextAlignment(.center).frame(maxWidth: 440)
                Button { store.download(vm) } label: { Label("Продолжить загрузку", systemImage: "arrow.down.circle").padding(.horizontal, 12) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge)
            }
        }
        .foregroundStyle(.white)
    }
    private func detail(_ d: Store.Download) -> String {
        func size(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }
        var text = String(localized: "\(size(d.done)) из \(size(d.total)), \(size(Int64(d.rate)))/с")
        if d.rate > 1000 {
            let left = Duration.seconds(Double(d.total - d.done) / d.rate)
            text += ", " + String(localized: "осталось \(left.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))")
        }
        return text
    }
}

struct DetailView: View {
    enum Tab: CaseIterable { case overview, settings, snapshots
        var title: LocalizedStringKey { switch self { case .overview: "Обзор"; case .settings: "Настройки"; case .snapshots: "Снимки" } }
    }

    @EnvironmentObject var store: Store
    let vm: VMConfig
    @State private var tab = Tab.overview
    @State private var confirmDelete = false
    @State private var confirmForce = false
    @State private var restoring: Snapshot?

    private var state: RunState { store.state(vm) }
    private var config: Binding<VMConfig> { Binding(get: { vm }, set: { store.save($0) }) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Раздел", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.title) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.vertical, 12)
            switch tab {
            case .overview: overview
            case .settings: SettingsView(vm: config, locked: state != .off)
            case .snapshots: snapshots
            }
        }
        .navigationTitle(vm.name)
        .navigationSubtitle(state.title)
        .task(id: state) { await store.loadSnapshots(vm) }
        .toolbar {
            switch state {
            case .off:
                Button("Запустить", systemImage: "play.fill") { store.start(vm) }.disabled(store.busy != nil || vm.download != nil)
            case .running:
                Button("Пауза", systemImage: "pause.fill") { store.pause(vm) }
                Button("Завершить работу", systemImage: "power") { store.shutdown(vm) }
                Button("Выключить принудительно", systemImage: "xmark.octagon") { confirmForce = true }
            case .paused:
                Button("Продолжить", systemImage: "play.fill") { store.resume(vm) }
                Button("Выключить принудительно", systemImage: "xmark.octagon") { confirmForce = true }
            }
        }
        .confirmationDialog("Переместить «\(vm.name)» в Корзину?", isPresented: $confirmDelete) {
            Button("Переместить в Корзину", role: .destructive) { store.delete(vm) }
        }
        .confirmationDialog("Выключить принудительно? Несохранённые данные пропадут.", isPresented: $confirmForce) {
            Button("Выключить", role: .destructive) { store.forceOff(vm) }
        }
        .confirmationDialog("Вернуться к снимку? Всё, что изменилось после него, пропадёт.",
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            presenting: restoring) { snap in
            Button("Вернуться", role: .destructive) { Task { await store.snapshot("-a", snap.name, vm) } }
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let session = store.sessions[vm.id] {
                    RunningView(session: session, vm: vm)
                } else if vm.download != nil {
                    ScreenFrame(image: nil) { DownloadView(vm: vm) }
                } else {
                    ScreenFrame(image: nil) {
                        VStack(spacing: 18) {
                            MachineIcon(vm: vm, size: 76).shadow(radius: 12, y: 4)
                            Text(vm.name).font(.title.weight(.semibold)).foregroundStyle(.white)
                            Button { store.start(vm) } label: {
                                Label(vm.installing ? "Начать установку" : "Запустить", systemImage: "play.fill").padding(.horizontal, 12)
                            }
                            .buttonStyle(.borderedProminent).controlSize(.extraLarge).disabled(store.busy != nil)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Открывать как").font(.title3.weight(.semibold))
                        ModePicker(selection: vm.mode, windows: vm.isWindows) { var new = vm; new.mode = $0; store.save(new) }
                    }
                }
                if !vm.isWindows, vm.download == nil { LinuxNote(vm: vm, off: state == .off) }
                if vm.installing, vm.isWindows, vm.download == nil {
                    HStack {
                        Text("Пройдите установку в окне Windows. После первого входа драйверы и агент поставятся сами.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Windows уже установлена") { var new = vm; new.installing = false; store.save(new) }.disabled(state != .off)
                    }
                }
                HStack(spacing: 24) {
                    Label("Ядер: \(vm.cpus)", systemImage: "cpu")
                    Label("\(vm.memoryGB) ГБ", systemImage: "memorychip")
                    Label { Text(store.diskUsage(vm), format: .byteCount(style: .file)) } icon: { Image(systemName: "internaldrive") }
                        .help("Столько диск Windows занимает на Mac. Предел: \(vm.diskGB) ГБ")
                    if vm.accelerated && Engine3D.bundled != nil { Label("3D через Metal", systemImage: "cube.transparent") }
                    Spacer()
                    Menu("Ещё") {
                        MachineMenu(vm: vm)
                        Divider()
                        Button("Удалить машину…", role: .destructive) { confirmDelete = true }.disabled(state != .off)
                    }.fixedSize()
                }
                .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
    }

    private var snapshots: some View {
        Form {
            Section {
                ForEach(store.snapshots[vm.id] ?? []) { snap in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(snap.name)
                            Text(Date(timeIntervalSince1970: snap.date), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Вернуться") { restoring = snap }.disabled(state != .off)
                        Button("Удалить", role: .destructive) { Task { await store.snapshot("-d", snap.name, vm) } }
                    }
                }
                Button("Сделать снимок") {
                    let name = Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
                    Task { await store.snapshot("-c", name, vm) }
                }
            } footer: {
                if state != .off { Text("Вернуться к снимку можно, когда машина выключена. Снимок работающей Windows сохраняет диск, но не открытые программы.").foregroundStyle(.secondary) }
            }
            .disabled(store.busy != nil)
            Section {
                Picker("Каждый день", selection: config.dailySnapshots) {
                    Text("Не делать").tag(0)
                    ForEach([3, 7, 14], id: \.self) { Text("Хранить последние \($0)").tag($0) }
                }
            } header: { Text("Автоматические снимки") } footer: {
                Text("Раз в день, пока Windows работает или при её запуске. Старые удаляются сами, ваши ручные снимки остаются. Это не замена резервной копии: снимки лежат на том же диске Mac.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Экран машины: живая миниатюра или заставка с кнопкой.
struct ScreenFrame<Overlay: View>: View {
    let image: CGImage?
    @ViewBuilder let overlay: Overlay

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.16, blue: 0.36), Color(red: 0.05, green: 0.42, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit() }
            overlay
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
    }
}

struct ModePicker: View {
    let selection: ViewMode
    var windows = true
    var coherence = true
    let select: (ViewMode) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(ViewMode.allCases.filter { windows || $0 != .coherence }, id: \.self) { mode in
                let on = mode == selection
                Button { select(mode) } label: {
                    VStack(spacing: 8) {
                        Image(systemName: mode.icon).font(.title2)
                        Text(mode.title).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .foregroundStyle(on ? Color.white : .primary)
                    .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.5)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(mode == .coherence && !coherence)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct USBMenu: View {
    @EnvironmentObject var store: Store
    let vm: VMConfig
    @ObservedObject var session: Session
    @State private var devices: [USBDevice] = []

    var body: some View {
        Menu("USB", systemImage: "cable.connector") {
            ForEach(devices) { d in
                Toggle(d.name, isOn: Binding(get: { session.usb.contains(d.id) }, set: { store.usb(d, on: $0, vm) }))
            }
            if devices.isEmpty { Text("Подходящих устройств нет") }
            Divider()
            Text("Флешки видны в Windows на диске Z:")
            Text("Сканер в режиме клавиатуры работает и так")
        }
        .fixedSize()
        .onAppear { devices = USBDevice.available() }
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            let new = USBDevice.available()
            if new != devices { devices = new }
        }
    }
}

struct RunningView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var session: Session
    let vm: VMConfig
    @State private var search = ""

    private var apps: [GuestApp] {
        search.isEmpty ? session.apps : session.apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Button { store.open(vm) } label: {
                ScreenFrame(image: store.isLocked(vm) ? nil : session.preview) {
                    if store.isLocked(vm) {
                        Label("Открыть с Touch ID или паролем", systemImage: "lock.fill").font(.title2).foregroundStyle(.white)
                    } else if store.state(vm) == .paused {
                        Color.black.opacity(0.45)
                        Label("Продолжить", systemImage: "play.fill").font(.title2).foregroundStyle(.white)
                    } else if session.preview == nil { ProgressView().controlSize(.large).tint(.white) }
                }
            }
            .buttonStyle(.plain).accessibilityLabel("Показать экран Windows")
            ModePicker(selection: session.mode, windows: vm.isWindows, coherence: session.agentConnected) { store.setMode($0, vm) }
            if vm.isWindows, let problem = session.coherenceProblem { Text(problem).foregroundStyle(.secondary) }
            if vm.isWindows { AgentWarning(session: session, version: store.agentVersion) }
            if let problem = session.sharesProblem { Text(problem).foregroundStyle(.secondary) }
            if let file = session.transfer {
                HStack { ProgressView().controlSize(.small); Text("Передаю «\(file)»…") }
            }
            if let stats = session.stats { StatsView(stats: stats, history: session.cpuHistory) }
            HStack {
                Button("Снимок экрана", systemImage: "camera") { store.screenshot(vm) }
                Menu("Клавиши", systemImage: "keyboard") {
                    Button("Ctrl + Alt + Del") { session.press([0x1d, 0x38, 0xd3]) }
                    if vm.isWindows {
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
                }.fixedSize()
                USBMenu(vm: vm, session: session)
                if vm.isWindows { Button("Освободить место", systemImage: "sparkles") { session.ask(["t": "trim"]) }
                    .disabled(!session.agentConnected).help("Возвращает Mac место, которое Windows больше не занимает. Windows попросит подтверждение.") }
            }
            if !session.apps.isEmpty {
                HStack {
                    Text("Программы Windows").font(.title3.weight(.semibold))
                    Text("Правой кнопкой — добавить в Dock").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    TextField("Найти", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(apps) { app in AppTile(app: app, icon: session.icons[app.path]) { store.launch(app, vm) }
                            .contextMenu {
                                Button("Открыть") { store.launch(app, vm) }
                                Button("Добавить в Dock") { Task { await store.pin(app, vm, dock: true) } }
                                Button("Создать значок на Mac") { Task { await store.pin(app, vm, dock: false) } }
                            }
                    }
                }
            }
        }
    }
}

private struct AppTile: View {
    let app: GuestApp
    let icon: NSImage?
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                if let icon { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 40, height: 40) }
                else { Image(systemName: "app.dashed").font(.system(size: 32)).foregroundStyle(.secondary).frame(width: 40, height: 40) }
                Text(app.name).font(.caption).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(8)
            .background(.quaternary.opacity(hover ? 0.8 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(app.name)
    }
}

/// Нагрузка Windows: процессор, память, диск.
private struct StatsView: View {
    let stats: GuestStats
    let history: [Int]

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                line(String(localized: "Процессор"), "\(stats.cpu) %")
                GeometryReader { g in
                    Path { p in
                        for (i, v) in history.enumerated() {
                            let point = CGPoint(x: g.size.width * CGFloat(i) / 59, y: g.size.height * (1 - CGFloat(v) / 100))
                            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                        }
                    }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }.frame(height: 24)
            }
            meter(String(localized: "Память"), stats.memoryUsed, stats.memoryTotal)
            meter(String(localized: "Диск C:"), stats.diskTotal - stats.diskFree, stats.diskTotal)
        }
    }
    private func line(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundStyle(.secondary).monospacedDigit() }.font(.callout)
    }
    private func meter(_ name: String, _ used: Double, _ total: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            line(name, String(localized: "\(used.formatted(.number.precision(.fractionLength(1)))) из \(total.formatted(.number.precision(.fractionLength(0)))) ГБ"))
            ProgressView(value: min(used, total), total: max(total, 0.1))
        }
    }
}

struct SharedFoldersSection: View {
    @Binding var vm: VMConfig
    @State private var picking = false

    var body: some View {
        Section {
            ForEach(vm.shares) { folder in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 20, height: 20)
                    VStack(alignment: .leading) {
                        Text(folder.name)
                        Text((folder.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Только чтение", isOn: Binding(
                        get: { folder.readOnly },
                        set: { on in vm.shares = vm.shares.map { var f = $0; if f.id == folder.id { f.readOnly = on }; return f } }))
                        .toggleStyle(.checkbox)
                    Button("Убрать", systemImage: "minus.circle") { vm.shares.removeAll { $0.id == folder.id } }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            Button("Добавить папку…") { picking = true }
                .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
                    for url in (try? result.get()) ?? [] where !vm.shares.contains(where: { $0.path == url.path }) {
                        vm.shares.append(SharedFolder(path: url.path))
                    }
                }
        } header: { Text("Общие папки Mac") } footer: {
            Text(verbatim: !vm.isWindows ? String(localized: "В Linux папки появятся в ~/Mac после настройки с диска OKNO.")
                 : SharedFolderServer.isAvailable
                 ? String(localized: "В Windows: диск Z: и \\\\Mac\\Home. Windows видит только папки из этого списка. Папка «только чтение» открывается отдельно: \\\\Mac\\Имя.")
                 : String(localized: "Общие папки недоступны: в этой копии Okno нет Samba. Скачайте Okno заново."))
                .foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Binding var vm: VMConfig
    let locked: Bool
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

    var body: some View {
        Form {
            Section("Производительность") {
                ResourceFields(vm: $vm)
                if vm.isWindows { Picker("Видеокарта", selection: $vm.display) {
                    Text("Базовая, без драйверов").tag(DisplayDevice.basic)
                    Text("virtio-gpu, нужен драйвер").tag(DisplayDevice.virtio)
                } }
            }.disabled(locked)
            Section {
                Toggle("Ускорение 3D через Metal", isOn: $vm.accelerated)
            } footer: {
                Text(!vm.isWindows ? "Рабочий стол рисует видеокарта Mac. Если картинка ломается, выключите ускорение." : "Windows рисует видеокартой Mac. Драйвер ещё считается экспериментальным: если картинка ломается, выключите ускорение. При следующем запуске Windows вернёт прежний драйвер и один раз перезагрузится.").foregroundStyle(.secondary)
            }.disabled(locked || (vm.installing && vm.isWindows) || Engine3D.bundled == nil)
            Section("Машина") {
                TextField("Имя", text: $vm.name)
                Picker("Цвет значка", selection: Binding(get: { vm.color ?? 0 }, set: { vm.color = $0 })) {
                    ForEach(MachineIcon.colors.indices, id: \.self) { Text(MachineIcon.colors[$0].name).tag($0) }
                }
                Toggle("Запускать вместе с Okno", isOn: $vm.startsWithApp)
                Picker("Когда закрывают окно", selection: $vm.onClose) { ForEach(CloseAction.allCases, id: \.self) { Text($0.title).tag($0) } }
                if vm.isWindows { Picker("Автопауза, когда Windows не пользуются", selection: $vm.pauseAfter) {
                    Text("Никогда").tag(0)
                    ForEach([5, 15, 30, 60], id: \.self) { Text("Через \($0) мин").tag($0) }
                } }
                LabeledContent("Диск: до \(vm.diskGB) ГБ") {
                    Menu("Увеличить") {
                        ForEach([64, 128, 256, 512, 1024].filter { $0 > vm.diskGB }, id: \.self) { size in
                            Button("До \(size) ГБ") { Task { await store.grow(vm, to: size) } }
                        }
                    }.fixedSize().disabled(locked || store.busy != nil)
                }
            }
            Section {
                Picker("Разрешение", selection: $vm.screenSize) {
                    Text("По размеру окна").tag(ScreenSize?.none)
                    ForEach(sizes, id: \.self) { Text(verbatim: "\($0.width) × \($0.height)").tag(ScreenSize?.some($0)) }
                }
                if vm.isWindows { scale("Масштаб", $vm.screenScale); scale("Масштаб в Coherence", $vm.coherenceScale) }
                Toggle("Полное разрешение Retina", isOn: $vm.retina)
                if vm.isWindows {
                    Toggle("Показывать панель задач в Coherence", isOn: $vm.showTaskbar)
                    Toggle("Coherence на всех мониторах", isOn: $vm.usesAllScreens)
                    Toggle("Значки открытых программ Windows в Dock и ⌘Tab", isOn: $vm.showsDockIcons)
                }
            } header: { Text("Экран") } footer: {
                if vm.isWindows { Text("Если сменить разрешение или масштаб в самой Windows, Okno запомнит их и покажет здесь. В Coherence размер всегда равен экрану Mac.").foregroundStyle(.secondary) }
            }
            Section("Интеграция") {
                if vm.isWindows {
                    Picker("Общий буфер обмена", selection: $vm.clipboardMode) { ForEach(ClipboardMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                } else { Toggle("Общий буфер обмена: текст и картинки", isOn: $vm.clipboard) }
                Toggle("Клавиша ⌘ работает как Ctrl", isOn: $vm.commandIsControl)
                if vm.isWindows {
                    Toggle("Светлая и тёмная тема, как на Mac", isOn: $vm.followsTheme)
                    Toggle("Общая раскладка клавиатуры", isOn: $vm.followsLayout)
                    Toggle("Своя раскладка у каждой программы Windows", isOn: $vm.layoutPerApp).disabled(!vm.followsLayout)
                    Toggle("Уведомления Windows в Центре уведомлений", isOn: $vm.notifications)
                    Toggle("Показывать флешки в Windows", isOn: $vm.sharesVolumes)
                    Toggle("Печатать сразу, без окна печати", isOn: $vm.printsDirectly)
                }
            }
            Section {
                Toggle("Спрашивать Touch ID или пароль Mac", isOn: Binding(get: { vm.needsAuth }, set: { store.setProtection($0, vm) }))
            } header: { Text("Защита") } footer: {
                Text("Okno спросит при запуске и каждый раз, когда вы снова открываете закрытое окно. Диск машины при этом не шифруется.").foregroundStyle(.secondary)
            }
            if !vm.pinned.isEmpty {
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
            }
            SharedFoldersSection(vm: $vm).disabled(locked)
            if vm.isWindows { OpenersSection(vm: $vm, session: store.sessions[vm.id]) }
            Section("Устройства") {
                Toggle("Звук", isOn: $vm.sound)
                Toggle("Микрофон", isOn: $vm.microphone).disabled(!vm.sound)
                if !vm.isWindows {
                    Toggle("Подключать установочный диск", isOn: $vm.installing)
                    if vm.installing { FileField(title: String(localized: "Образ ISO для ARM64"), path: $vm.windowsISO) }
                }
            }.disabled(locked)
            Section {
                Toggle("Отдельный адрес в локальной сети", isOn: $vm.bridged)
            } header: { Text("Сеть") } footer: {
                Text("Windows получит свой адрес от роутера, и кассы и другие компьютеры смогут к ней подключаться. При каждом запуске Windows macOS спросит пароль администратора. Чтобы открыть один порт, хватит проброса ниже: пароль для него не нужен.").foregroundStyle(.secondary)
            }.disabled(locked)
            Section("Проброс портов") {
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
            }.disabled(locked)
            if locked { Text("Часть настроек меняется только у выключенной машины.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }
}
