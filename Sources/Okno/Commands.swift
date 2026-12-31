import AppIntents
import OknoCore

/// Программа Windows в «Быстрых командах», Spotlight и Siri.
struct ProgramEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Программа Windows"
    static let defaultQuery = ProgramQuery()
    let id: String   // машина и путь к ярлыку
    let name: String
    let machine: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(machine)") }
}

struct ProgramQuery: EntityStringQuery {
    @MainActor private func all() async throws -> [ProgramEntity] {
        let store = try await Commands.store()
        return store.vms.filter { $0.isWindows && !$0.installing }.flatMap { vm in
            store.home(vm, .max).map { ProgramEntity(id: "\(vm.id.uuidString)|\($0.path)", name: $0.name, machine: vm.name) }
        }
    }
    func entities(for identifiers: [String]) async throws -> [ProgramEntity] { try await all().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [ProgramEntity] { try await all().filter { $0.name.localizedCaseInsensitiveContains(string) } }
    /// Siri запоминает названия только из этого списка, а он у неё ограничен.
    func suggestedEntities() async throws -> [ProgramEntity] { try await Array(all().prefix(40)) }
}

struct MachineEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Машина Okno"
    static let defaultQuery = MachineQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct MachineQuery: EntityStringQuery {
    @MainActor private func all() async throws -> [MachineEntity] {
        try await Commands.store().vms.filter { !$0.installing && $0.download == nil }.map { MachineEntity(id: $0.id, name: $0.name) }
    }
    func entities(for identifiers: [UUID]) async throws -> [MachineEntity] { try await all().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [MachineEntity] { try await all().filter { $0.name.localizedCaseInsensitiveContains(string) } }
    func suggestedEntities() async throws -> [MachineEntity] { try await all() }
}

struct CommandError: Error, CustomLocalizedStringResourceConvertible {
    let localizedStringResource: LocalizedStringResource
    init(_ text: LocalizedStringResource) { localizedStringResource = text }
}

@MainActor
enum Commands {
    /// Okno могло только что запуститься ради этой команды.
    static func store() async throws -> Store {
        for _ in 0..<50 {
            if let store = AppDelegate.store { return store }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw CommandError("Откройте Okno и повторите.")
    }
    /// Названная машина, иначе работающая, иначе первая.
    static func machine(_ chosen: MachineEntity?) async throws -> (Store, VMConfig) {
        let store = try await store()
        let ready = store.vms.filter { !$0.installing && $0.download == nil }
        let vm = chosen.map { id in ready.first { $0.id == id.id } } ?? ready.first { store.state($0) != .off } ?? ready.first
        guard let vm else { throw CommandError("В Okno нет готовой машины.") }
        return (store, vm)
    }
    /// Команды, у которых есть смысл только для включённой машины.
    static func running(_ chosen: MachineEntity?) async throws -> (Store, VMConfig) {
        let (store, vm) = try await machine(chosen)
        guard store.state(vm) != .off else { throw CommandError("«\(vm.name)» выключена.") }
        return (store, vm)
    }
}

struct OpenProgramIntent: AppIntent {
    static let title: LocalizedStringResource = "Открыть программу Windows"
    static let description = IntentDescription("Включает Windows, если нужно, и открывает программу.")
    static let openAppWhenRun = true
    @Parameter(title: "Программа") var program: ProgramEntity
    static var parameterSummary: some ParameterSummary { Summary("Открыть \(\.$program)") }

    @MainActor func perform() async throws -> some IntentResult {
        let store = try await Commands.store()
        let parts = program.id.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let vm = store.vms.first(where: { $0.id.uuidString == parts[0] }),
              let app = store.apps(vm).first(where: { $0.path == parts[1] }) else { throw CommandError("Этой программы в Windows больше нет.") }
        store.launch(app, vm)
        return .result()
    }
}

struct StartIntent: AppIntent {
    static let title: LocalizedStringResource = "Включить Windows"
    static let description = IntentDescription("Включает машину или снимает её с паузы и показывает экран.")
    static let openAppWhenRun = true
    @Parameter(title: "Машина") var machine: MachineEntity?
    @MainActor func perform() async throws -> some IntentResult {
        let (store, vm) = try await Commands.machine(machine)
        store.open(vm)
        return .result()
    }
}

struct PauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Поставить Windows на паузу"
    static let description = IntentDescription("Освобождает процессор Mac. Программы в Windows остаются открытыми.")
    @Parameter(title: "Машина") var machine: MachineEntity?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let (store, vm) = try await Commands.running(machine)
        if store.state(vm) == .running { store.pause(vm) }
        return .result(dialog: "«\(vm.name)» на паузе.")
    }
}

struct ShutdownIntent: AppIntent {
    static let title: LocalizedStringResource = "Выключить Windows"
    static let description = IntentDescription("Завершает работу Windows, как через «Пуск». О несохранённых документах Windows спросит сама.")
    @Parameter(title: "Машина") var machine: MachineEntity?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let (store, vm) = try await Commands.running(machine)
        store.shutdown(vm)
        return .result(dialog: "«\(vm.name)» выключается.")
    }
}

struct SnapshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Сделать снимок диска Windows"
    static let description = IntentDescription("К снимку можно вернуться в настройках машины.")
    @Parameter(title: "Машина") var machine: MachineEntity?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let (store, vm) = try await Commands.machine(machine)
        guard store.busy == nil else { throw CommandError("Okno занято. Повторите чуть позже.") }
        let old = store.snapshots[vm.id]?.count ?? 0
        await store.snapshot("-c", Store.stamp(), vm)
        guard (store.snapshots[vm.id]?.count ?? 0) > old else { throw CommandError("Снимок не сделан. Причина показана в окне Okno.") }
        return .result(dialog: "Снимок «\(vm.name)» готов.")
    }
}

struct BackupIntent: AppIntent {
    static let title: LocalizedStringResource = "Сделать резервную копию Windows"
    static let description = IntentDescription("Копирует машину в папку, выбранную в её настройках.")
    @Parameter(title: "Машина") var machine: MachineEntity?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let (store, vm) = try await Commands.machine(machine)
        guard let plan = vm.backup else { throw CommandError("Сначала выберите папку для копий в настройках «\(vm.name)».") }
        guard Backup.isAvailable(plan) else { throw CommandError("Диск с резервными копиями не подключён.") }
        guard store.backups.job == nil else { throw CommandError("Копия уже делается.") }
        store.backups.create(vm)
        guard store.backups.job != nil else { throw CommandError("Копию сейчас сделать нельзя.") }
        return .result(dialog: "Начинаю копировать «\(vm.name)».")
    }
}

struct OknoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenProgramIntent(), phrases: ["Открой \(\.$program) в \(.applicationName)", "Открой программу в \(.applicationName)"],
                    shortTitle: "Открыть программу", systemImageName: "square.grid.2x2")
        AppShortcut(intent: StartIntent(), phrases: ["Включи \(.applicationName)", "Включи Windows в \(.applicationName)"], shortTitle: "Включить Windows", systemImageName: "play.fill")
        AppShortcut(intent: PauseIntent(), phrases: ["Поставь \(.applicationName) на паузу"], shortTitle: "Пауза", systemImageName: "pause.fill")
        AppShortcut(intent: ShutdownIntent(), phrases: ["Выключи Windows в \(.applicationName)"], shortTitle: "Выключить Windows", systemImageName: "power")
        AppShortcut(intent: SnapshotIntent(), phrases: ["Сделай снимок \(.applicationName)"], shortTitle: "Снимок диска", systemImageName: "clock.arrow.circlepath")
        AppShortcut(intent: BackupIntent(), phrases: ["Сделай резервную копию \(.applicationName)"], shortTitle: "Резервная копия", systemImageName: "externaldrive")
    }
}
