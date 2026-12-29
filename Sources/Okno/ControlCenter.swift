import SwiftUI
import OknoCore

/// Значок в строке меню: состояние машин и быстрые действия.
struct ControlCenter: View {
    @ObservedObject var store: Store
    @ObservedObject var tools: ToolBox
    @AppStorage("menuBar") private var shown = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            if store.vms.isEmpty { Text("Машин пока нет").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 18) }
            ForEach(store.vms.filter { store.sessions[$0.id] != nil }) { vm in
                if let session = store.sessions[vm.id] { RunningCard(store: store, vm: vm, session: session) }
            }
            let off = store.vms.filter { store.sessions[$0.id] == nil }
            if !off.isEmpty {
                VStack(spacing: 2) { ForEach(off) { vm in OffRow(store: store, vm: vm) } }.padding(6).background(Card())
            }
            HStack(spacing: 14) {
                Button("Открыть Okno") { act { openWindow(id: "main"); NSApp.activate() } }
                Spacer()
                Menu {
                    ForEach(ToolBox.all) { tool in
                        switch tool.kind {
                        case .action: Button(tool.name, systemImage: tool.icon) { act { tools.run(tool) } }
                        case .toggle(let key): Toggle(tool.name, isOn: Binding(get: { tools[keyPath: key] }, set: { tools[keyPath: key] = $0 }))
                        default: EmptyView()
                        }
                    }
                } label: { Label("Инструменты", systemImage: "wrench.and.screwdriver") }
                Menu {
                    Button("Проверить обновления…") { act { Updater.shared.check() } }
                    Button("Собрать отчёт о работе…") { act { store.saveReport() } }
                    Divider()
                    Button("Убрать Okno из строки меню") { shown = false }
                    Button("Завершить Okno") { NSApp.terminate(nil) }
                } label: { Label("Ещё", systemImage: "ellipsis.circle") }
            }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
            .buttonStyle(.borderless).padding(.horizontal, 6)
        }
        .padding(12).frame(width: 340)
    }
}

extension ControlCenter {
    /// Только для проверок: тот же центр в обычном окне.
    static func debugWindow(_ store: Store, _ file: String) {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ControlCenter(store: store, tools: ToolBox()).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        window.title = "center"
        window.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
            window.close()
        }
    }
}

/// Действие, после которого окошко центра закрывается, как в Пункте управления.
@MainActor private func act(_ work: () -> Void) {
    NSApp.windows.first { $0.isVisible && $0.className.contains("MenuBarExtra") }?.close()
    work()
}

private struct Card: View {
    var body: some View { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.5)) }
}

private struct OffRow: View {
    let store: Store
    let vm: VMConfig
    var body: some View {
        HStack(spacing: 10) {
            MachineIcon(vm: vm, size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(vm.name).lineLimit(1)
                Text(store.downloadTitle(vm) ?? store.state(vm).title).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button("Запустить «\(vm.name)»", systemImage: "play.fill") { act { store.start(vm) } }
                .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).disabled(vm.download != nil)
        }.padding(6)
    }
}

private struct RunningCard: View {
    let store: Store
    let vm: VMConfig
    @ObservedObject var session: Session

    private var state: RunState { store.state(vm) }
    private var quick: [GuestApp] {
        var seen = Set<String>()
        return (vm.recent + vm.pinned).filter { seen.insert($0.path).inserted }.prefix(4).map { GuestApp(name: $0.name, path: $0.path) }
    }

    private var clipboard: String {
        switch session.clipboardState {
        case .off: String(localized: "Выключен")
        case .waiting: String(localized: "Ждёт Windows")
        case .ready: String(localized: "Работает")
        case .busy: String(localized: "Занят другой программой")
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MachineIcon(vm: vm, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vm.name).font(.headline).lineLimit(1)
                    HStack(spacing: 5) { Circle().fill(state.color).frame(width: 7, height: 7); Text(state.title).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                round(state == .paused ? "Продолжить" : "Пауза", state == .paused ? "play.fill" : "pause.fill") { state == .paused ? store.resume(vm) : store.pause(vm) }
                round("Снимок экрана", "camera") { act { store.screenshot(vm) } }.disabled(store.isLocked(vm))
                round("Завершить работу", "power") { act { store.shutdown(vm) } }
            }
            if state == .running, let stats = session.stats {
                HStack(spacing: 14) {
                    gauge("Процессор", Double(stats.cpu) / 100, "\(stats.cpu) %")
                    gauge("Память", stats.memoryUsed / max(1, stats.memoryTotal), "\(gb(stats.memoryUsed)) / \(String(localized: "\(gb(stats.memoryTotal)) ГБ"))")
                }
            }
            VStack(spacing: 5) {
                row("Видеоускорение", session.accelerated ? "Metal" : String(localized: "Выключено"), session.accelerated)
                if state == .running { FrameRow(session: session) }
                if vm.isWindows {
                    row("Агент Windows", session.agentConnected ? String(localized: "Подключён") : String(localized: "Не подключён"), session.agentConnected)
                    if session.agentConnected {
                        row("Буфер обмена", clipboard, session.clipboardState == .ready)
                        if !vm.shares.isEmpty { row("Общие папки", session.foldersReady ? String(localized: "Подключены") : String(localized: "Не подключены"), session.foldersReady) }
                    }
                }
            }
            .font(.callout)
            if vm.isWindows, !store.isLocked(vm) { actions }
        }
        .padding(12).background(Card())
    }

    @ViewBuilder private var actions: some View {
        AgentWarning(session: session, version: store.agentVersion)
        if session.agentConnected {
            HStack(alignment: .top, spacing: 2) {
                tile(String(localized: "Проводник"), Image(systemName: "folder.fill")) { store.launch(GuestApp(name: String(localized: "Проводник"), path: "explorer.exe"), vm, remember: false) }
                ForEach(quick.prefix(4)) { app in
                    tile(app.name, session.icons[app.path].map(Image.init(nsImage:)) ?? Image(systemName: "app.dashed")) { store.launch(app, vm) }
                }
                Spacer(minLength: 0)
            }
            HStack {
                Menu("Программы") { ForEach(session.apps) { app in Button(app.name) { act { store.launch(app, vm) } } } }.disabled(session.apps.isEmpty)
                Menu(session.mode.title) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Toggle(mode.title, isOn: Binding(get: { session.mode == mode }, set: { _ in act { store.setMode(mode, vm) } }))
                    }
                }
                Menu("Ещё") {
                    Button("Сделать снимок диска") { act { Task { await store.snapshot("-c", Store.stamp(), vm) } } }
                    Button("Перезапустить агент") { session.restartAgent() }
                }
            }.controlSize(.small)
        }
    }

    private func gb(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(1))) }
    private func round(_ title: LocalizedStringKey, _ icon: String, _ work: @escaping () -> Void) -> some View {
        Button(title, systemImage: icon, action: work).labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).help(title)
    }
    private func gauge(_ title: LocalizedStringKey, _ value: Double, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(minLength: 4); Text(text).foregroundStyle(.secondary).monospacedDigit() }.font(.caption).lineLimit(1)
            ProgressView(value: min(1, max(0, value))).tint(value > 0.9 ? .orange : .accentColor)
        }
    }
    private func row(_ title: LocalizedStringKey, _ value: String, _ good: Bool) -> some View {
        HStack(spacing: 6) { Text(title); Spacer(); Circle().fill(good ? .green : .secondary.opacity(0.5)).frame(width: 7, height: 7); Text(value).foregroundStyle(.secondary) }
    }
    private func tile(_ name: String, _ icon: Image, _ work: @escaping () -> Void) -> some View {
        Button { act(work) } label: {
            VStack(spacing: 4) {
                icon.resizable().scaledToFit().frame(width: 28, height: 28).foregroundStyle(.tint)
                Text(name).font(.caption2).lineLimit(1)
            }.frame(width: 59).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name)
    }
}

/// Кадры считаются только пока центр открыт. Windows присылает кадр, когда на экране что-то меняется.
private struct FrameRow: View {
    let session: Session
    @State private var rate: Int?
    var body: some View {
        HStack {
            Text("Кадры экрана")
            Spacer()
            if let rate { Text(rate == 0 ? String(localized: "Экран не меняется") : String(localized: "\(rate) в секунду")).foregroundStyle(.secondary).monospacedDigit() }
        }
        .task {
            var last = session.frames, time = ContinuousClock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let now = ContinuousClock.now, new = session.frames, passed = Double((now - time).components.attoseconds) / 1e18 + Double((now - time).components.seconds)
                rate = Int((Double(new - last) / passed).rounded())
                last = new; time = now
            }
        }
    }
}

/// Агент обычно обновляется сам за полминуты после запуска Windows. Предупреждаем, только если этого не случилось.
struct AgentWarning: View {
    @ObservedObject var session: Session
    let version: String
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            if session.agentIsOld(than: version, now: time.date) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    if session.agentVersion.isEmpty { Text("Агент в Windows от другой версии Okno. Перезапустите Windows, и он обновится.") }
                    else {
                        Text("Агент в Windows от другой версии Okno. Часть функций может не работать.")
                        Spacer()
                        Button("Обновить агент") { session.updateAgent() }.help("Windows попросит подтверждение.")
                    }
                }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension Session {
    var accelerated: Bool { graphics == "3D" || (!vm.isWindows && uses3D) }
    func agentIsOld(than version: String, now: Date = .now) -> Bool {
        guard agentConnected, !version.isEmpty, agentVersion != version, let connectedAt else { return false }
        return now.timeIntervalSince(connectedAt) > 150
    }
    func restartAgent() { ask(["t": "restart"]) }
    func updateAgent() { ask(["t": "restart", "update": true]) }
}

// MARK: Отчёт

extension Store {
    /// Версия агента, которую ставит это Okno.
    var agentVersion: String { Self.bundledAgent }
    private static let bundledAgent = (try? AnswerFile.version(Engine3D.bundled?.driver)) ?? ""

    /// Файлы отчёта, уже без личных данных.
    func report() async -> [String: String] {
        for session in sessions.values where session.agentConnected { session.ask(["t": "report"]) }
        if sessions.values.contains(where: \.agentConnected) { try? await Task.sleep(for: .seconds(2)) }
        let info = Bundle.main.infoDictionary ?? [:], os = ProcessInfo.processInfo.operatingSystemVersion
        let space = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        var text = """
        Okno \(info["CFBundleShortVersionString"] ?? "?"), agent \(agentVersion)
        macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(Self.model), \(Host.totalCores) cores (\(Host.performanceCores) P), \(Host.memoryGB) GB, free disk \((space ?? 0) >> 30) GB
        engine 3D: \(Engine3D.bundled != nil), Samba: \(SharedFolderServer.isAvailable), language: \(Bundle.main.preferredLocalizations.first ?? "")


        """
        var logs: [String: String] = [:]
        for (i, vm) in vms.enumerated() {
            text += Diagnostics.summary(vm, number: i + 1, state: "\(state(vm))")
            text += "disk used = \(diskUsage(vm) >> 20) MB\n"
            if let s = sessions[vm.id] {
                text += "agent = \(s.agentConnected ? s.agentVersion.isEmpty ? "old" : s.agentVersion : "-")\nwindows = \(s.guestBuild)\ngraphics = \(s.graphics)\nfolders = \(s.foldersReady)\nframes = \(s.frames)\n"
                if let n = s.stats { text += "cpu = \(n.cpu) %, memory = \(n.memoryUsed) / \(n.memoryTotal) GB, C: free \(Int(n.diskFree)) / \(Int(n.diskTotal)) GB\n" }
                text += s.driverReport.joined(separator: "\n") + "\n"
            }
            text += "\n"
            if let log = try? String(contentsOf: paths(vm).log, encoding: .utf8), !log.isEmpty { logs["qemu-\(i + 1).log"] = String(log.suffix(200_000)) }
        }
        logs["report.txt"] = text
        logs["errors.txt"] = errors.joined(separator: "\n")
        let redactor = Redactor(secrets: Diagnostics.secrets(vms) + sessions.values.flatMap { $0.apps.map(\.name) })
        return logs.mapValues(redactor.clean)
    }
    private static let model: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var value = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &value, &size, nil, 0)
        return String(cString: value)
    }()

    /// Отчёт остаётся на Mac: куда его отправить, решает человек.
    func saveReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Okno-report.zip"
        panel.message = String(localized: "В отчёте версии, настройки и журналы без имён, папок, паролей и документов. Okno никуда его не отправляет.")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let files = await report()
            do { try await Task.detached { try Diagnostics.zip(files, to: url) }.value; NSWorkspace.shared.activateFileViewerSelecting([url]) }
            catch { self.error = error.localizedDescription }
        }
    }
}
