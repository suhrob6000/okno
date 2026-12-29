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
                                    Circle().fill(store.state(vm).color).frame(width: 7, height: 7)
                                    Text(store.state(vm).title).font(.caption).foregroundStyle(.secondary)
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
                    Button("Установить Windows…") { creating = true }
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
                        Text("Установите Windows 11 или перенесите готовую из другой программы.")
                    } actions: {
                        Button("Установить Windows") { creating = true }.buttonStyle(.borderedProminent)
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
    static let colors: [(name: String, value: Color)] = [("Синий", .blue), ("Бирюзовый", .teal), ("Зелёный", .green), ("Оранжевый", .orange), ("Красный", .red), ("Розовый", .pink), ("Фиолетовый", .purple), ("Серый", .gray)]
    let vm: VMConfig
    let size: CGFloat
    private var color: Color { Self.colors[min(max(vm.color ?? 0, 0), Self.colors.count - 1)].value }

    var body: some View {
        Image(systemName: "macwindow").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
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
        case .off: "Выключена"
        case .running: "Работает"
        case .paused: "На паузе"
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
            ForEach(Profile.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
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
                Text(path.map { ($0 as NSString).lastPathComponent } ?? "Не выбран")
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
        Host.apply(.performance, to: &vm)
        if VMConfig.validAccount(NSUserName()) { vm.account = NSUserName() }
        return vm
    }()
    private var accountOK: Bool { VMConfig.validAccount(vm.account ?? "") }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Образы") {
                    FileField(title: "Windows 11 ARM64", path: $vm.windowsISO)
                    FileField(title: "Драйверы virtio-win", path: $vm.driversISO)
                    HStack {
                        Link("Скачать Windows", destination: URL(string: "https://www.microsoft.com/software-download/windows11arm64")!)
                        Link("Скачать драйверы", destination: URL(string: "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso")!)
                    }.font(.callout)
                    Text("Без драйверов virtio-win не будет сети, Coherence, общего буфера обмена и подстройки разрешения.").font(.callout).foregroundStyle(.secondary)
                }
                Section("Машина") {
                    TextField("Имя", text: $vm.name)
                    ResourceFields(vm: $vm)
                    Stepper("Диск: до \(vm.diskGB) ГБ", value: $vm.diskGB, in: 64...512, step: 16)
                }
                Section("Вход в Windows") {
                    TextField("Имя пользователя", text: Binding(get: { vm.account ?? "" }, set: { vm.account = $0 }))
                    Text(accountOK ? "Windows создаст местную учётную запись без пароля. Аккаунт Microsoft можно добавить потом в её «Параметрах». Если оставить поле пустым, вход спросит мастер Windows, но в Windows Pro он может принять только рабочий аккаунт."
                                   : "До 20 знаков, без \" / \\ [ ] : ; | = , + * ? < > @ %").font(.callout).foregroundStyle(accountOK ? Color.secondary : .red)
                }
                if let error = store.error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                if let busy = store.busy { ProgressView().controlSize(.small); Text(busy) }
                Spacer()
                Button("Отмена", role: .cancel) { store.error = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Создать") {
                    store.error = nil
                    Task { if await store.create(vm) { created(vm.id); dismiss() } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(vm.windowsISO == nil || !accountOK || vm.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(store.busy != nil)
            .padding()
        }
        .frame(width: 540, height: 680)
        .onAppear { store.suggestImages(for: &vm) }
    }
}

struct DetailView: View {
    enum Tab: String, CaseIterable { case overview = "Обзор", settings = "Настройки", snapshots = "Снимки" }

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
            Picker("Раздел", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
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
                Button("Запустить", systemImage: "play.fill") { store.start(vm) }.disabled(store.busy != nil)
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
                        ModePicker(selection: vm.mode) { var new = vm; new.mode = $0; store.save(new) }
                    }
                }
                if vm.installing {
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
    var coherence = true
    let select: (ViewMode) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(ViewMode.allCases, id: \.self) { mode in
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
            ModePicker(selection: session.mode, coherence: session.agentConnected) { store.setMode($0, vm) }
            if let problem = session.coherenceProblem { Text(problem).foregroundStyle(.secondary) }
            if let problem = session.sharesProblem { Text(problem).foregroundStyle(.secondary) }
            if let file = session.transfer {
                HStack { ProgressView().controlSize(.small); Text("Передаю «\(file)»…") }
            }
            if let stats = session.stats { StatsView(stats: stats, history: session.cpuHistory) }
            HStack {
                Button("Снимок Windows", systemImage: "camera") { store.screenshot(vm) }
                Menu("Клавиши", systemImage: "keyboard") {
                    Button("Ctrl + Alt + Del") { session.press([0x1d, 0x38, 0xd3]) }
                    Button("Диспетчер задач") { session.press([0x1d, 0x2a, 0x01]) }
                    Button("Пуск") { session.press([0xdb]) }
                    Button("Показать рабочий стол") { session.press([0xdb, 0x20]) }
                    Button("Сменить раскладку") { session.press([0x38, 0x2a]) }
                    Button("Заблокировать Windows") { session.press([0xdb, 0x26]) }
                }.fixedSize()
                USBMenu(vm: vm, session: session)
                Button("Освободить место", systemImage: "sparkles") { session.ask(["t": "trim"]) }
                    .disabled(!session.agentConnected).help("Возвращает Mac место, которое Windows больше не занимает. Windows попросит подтверждение.")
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
                line("Процессор", "\(stats.cpu) %")
                GeometryReader { g in
                    Path { p in
                        for (i, v) in history.enumerated() {
                            let point = CGPoint(x: g.size.width * CGFloat(i) / 59, y: g.size.height * (1 - CGFloat(v) / 100))
                            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                        }
                    }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }.frame(height: 24)
            }
            meter("Память", stats.memoryUsed, stats.memoryTotal)
            meter("Диск C:", stats.diskTotal - stats.diskFree, stats.diskTotal)
        }
    }
    private func line(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundStyle(.secondary).monospacedDigit() }.font(.callout)
    }
    private func meter(_ name: String, _ used: Double, _ total: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            line(name, "\(used.formatted(.number.precision(.fractionLength(1)))) из \(total.formatted(.number.precision(.fractionLength(0)))) ГБ")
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
            Text(verbatim: SharedFolderServer.isAvailable
                 ? "В Windows: диск Z: и \\\\Mac\\Home. Windows видит только папки из этого списка. Папка «только чтение» открывается отдельно: \\\\Mac\\Имя."
                 : "Нужна Samba. Установите её в Терминале: brew install samba")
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
    private func scale(_ title: String, _ value: Binding<Int?>) -> some View {
        Picker(title, selection: value) {
            Text("Автоматически").tag(Int?.none)
            ForEach(VMConfig.scales.filter { $0 <= 300 || $0 == value.wrappedValue }, id: \.self) { Text("\($0) %").tag(Int?.some($0)) }
        }
    }

    var body: some View {
        Form {
            Section("Производительность") {
                ResourceFields(vm: $vm)
                Picker("Видеокарта", selection: $vm.display) {
                    Text("Базовая, без драйверов").tag(DisplayDevice.basic)
                    Text("virtio-gpu, нужен драйвер").tag(DisplayDevice.virtio)
                }
            }.disabled(locked)
            Section {
                Toggle("Ускорение 3D через Metal", isOn: $vm.accelerated)
            } footer: {
                Text("Windows рисует видеокартой Mac. Драйвер ещё считается экспериментальным: если картинка ломается, выключите ускорение. При следующем запуске Windows вернёт прежний драйвер и один раз перезагрузится.").foregroundStyle(.secondary)
            }.disabled(locked || vm.installing || Engine3D.bundled == nil)
            Section("Машина") {
                TextField("Имя", text: $vm.name)
                Picker("Цвет значка", selection: Binding(get: { vm.color ?? 0 }, set: { vm.color = $0 })) {
                    ForEach(MachineIcon.colors.indices, id: \.self) { Text(MachineIcon.colors[$0].name).tag($0) }
                }
                Toggle("Запускать вместе с Okno", isOn: $vm.startsWithApp)
                Picker("Когда закрывают окно", selection: $vm.onClose) { ForEach(CloseAction.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Автопауза, когда Windows не пользуются", selection: $vm.pauseAfter) {
                    Text("Никогда").tag(0)
                    ForEach([5, 15, 30, 60], id: \.self) { Text("Через \($0) мин").tag($0) }
                }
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
                scale("Масштаб", $vm.screenScale)
                scale("Масштаб в Coherence", $vm.coherenceScale)
                Toggle("Полное разрешение Retina", isOn: $vm.retina)
                Toggle("Показывать панель задач в Coherence", isOn: $vm.showTaskbar)
            } header: { Text("Экран") } footer: {
                Text("Если сменить разрешение или масштаб в самой Windows, Okno запомнит их и покажет здесь. В Coherence размер всегда равен экрану Mac.").foregroundStyle(.secondary)
            }
            Section("Интеграция") {
                Toggle("Общий буфер обмена: текст, картинки, файлы", isOn: $vm.clipboard)
                Toggle("Клавиша ⌘ работает как Ctrl", isOn: $vm.commandIsControl)
                Toggle("Уведомления Windows в Центре уведомлений", isOn: $vm.notifications)
                Toggle("Показывать флешки в Windows", isOn: $vm.sharesVolumes)
                Toggle("Печатать сразу, без окна печати", isOn: $vm.printsDirectly)
            }
            Section {
                Toggle("Спрашивать Touch ID или пароль Mac", isOn: Binding(get: { vm.needsAuth }, set: { store.setProtection($0, vm) }))
            } header: { Text("Защита") } footer: {
                Text("Okno спросит при запуске и каждый раз, когда вы снова открываете закрытое окно. Диск Windows при этом не шифруется.").foregroundStyle(.secondary)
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
            Section("Устройства") {
                Toggle("Звук", isOn: $vm.sound)
                Toggle("Микрофон", isOn: $vm.microphone).disabled(!vm.sound)
                FileField(title: "Драйверы virtio-win", path: $vm.driversISO)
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
                        TextField("Windows", value: $port.guest, format: .number.grouping(.never))
                        Toggle("Для всей сети", isOn: $port.lan).toggleStyle(.checkbox)
                        Button("Убрать", systemImage: "minus.circle") { vm.forwards.removeAll { $0.id == port.id } }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                Button("Добавить порт") { vm.forwards.append(PortForward(host: 3390, guest: 3389)) }
            }.disabled(locked)
            if locked { Text("Часть настроек меняется только у выключенной машины.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }
}
