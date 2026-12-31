import SwiftUI
import OknoCore

struct ContentView: View {
    enum Item: Hashable { case vm(UUID), tools }
    @EnvironmentObject var store: Store
    @State private var selection: Item?
    @State private var creating = false
    @State private var importing = false
    @State private var settings = false
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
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
                        
                    }
                }
                Section("Mac") { Label("Инструменты", systemImage: "wrench.and.screwdriver").tag(Item.tools) }
            }
            .onChange(of: selection) { settings = false }
            .onAppear {
                selection = selection ?? store.vms.first.map { .vm($0.id) }
                if store.vms.count == 1 { columns = .detailOnly }   // выбирать не из чего
            }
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
                DetailView(vm: store.vms.first { $0.id == id }!, add: { creating = true }, settings: $settings).id(id)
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
        let user = ProcessInfo.processInfo.environment["OKNO_DEBUG"] == nil ? NSUserName() : "User"   // на снимках для описания имени быть не должно
        if VMConfig.validAccount(user) { vm.account = user }
        return vm
    }()
    @State private var ownImage = false
    @State private var more = false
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
                    if needsFile { FileField(title: String(localized: "Образ ISO для ARM64"), path: $vm.windowsISO) }
                    else if vm.isWindows {
                        Picker("Язык Windows", selection: $language) { ForEach(WindowsLanguage.all, id: \.self) { Text(WindowsLanguage.name($0)).tag($0) } }
                    }
                    LabeledContent("Память и диск") { Text("\(vm.memoryGB) ГБ, диск до \(vm.diskGB) ГБ").foregroundStyle(.secondary) }
                    if vm.isWindows { LabeledContent("Вход в Windows") {
                        Text(verbatim: (vm.account ?? "").isEmpty ? String(localized: "спросит мастер Windows") : password.isEmpty ? String(localized: "\(vm.account ?? ""), без пароля") : String(localized: "\(vm.account ?? ""), с паролем")).foregroundStyle(.secondary)
                    } }
                } footer: { Text(imageNote).explains() }
                Section {
                    // Обычная кнопка: у DisclosureGroup нажимается только маленькая стрелка.
                    Button { withAnimation(.snappy(duration: 0.2)) { more.toggle() } } label: {
                        HStack { Text("Дополнительно"); Spacer(); Image(systemName: "chevron.right").rotationEffect(.degrees(more ? 90 : 0)).foregroundStyle(.secondary) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(more ? "Открыто" : "Закрыто")
                }
                if more { advanced }
                if let error = store.error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                if let busy = store.busy { ProgressView().controlSize(.small); Text(busy) }
                Spacer()
                Button("Отмена", role: .cancel) { store.error = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Установить") {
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
        .frame(width: 580, height: more ? 700 : 480)
    }

    @ViewBuilder private var advanced: some View {
        Section("Образ") {
            if vm.system != .other {
                Picker("Откуда", selection: $ownImage) {
                    Text("Скачать официальный").tag(false)
                    Text("Свой файл").tag(true)
                }.pickerStyle(.segmented)
            }
            if vm.isWindows, !ownImage {
                Picker("Редакция", selection: $vm.edition) {
                    Text("Выберу в установщике").tag(WindowsEdition?.none)
                    ForEach(WindowsEdition.allCases, id: \.self) { Text($0.name).tag(WindowsEdition?.some($0)) }
                }
            }
        }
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

