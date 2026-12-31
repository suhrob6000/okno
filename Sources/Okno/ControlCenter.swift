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
                if store.sessions.isEmpty, let vm = off.first(where: { $0.isWindows && !$0.installing && !store.isLocked($0) }), !store.home(vm, 4).isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        ForEach(store.home(vm, 8)) { app in ProgramTile(name: app.name, icon: store.icon(app, vm).map(Image.init(nsImage:)) ?? Image(systemName: "app.dashed")) { store.launch(app, vm) } }
                    }.padding(8).background(Card())
                }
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
    static func debugWindow(_ store: Store, _ file: String) { debugWindow(ControlCenter(store: store, tools: ToolBox()), file) }
    static func debugWindow(_ content: some View, _ file: String) {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content.background(Color(nsColor: .windowBackgroundColor))))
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
    @AppStorage("centerDetails") private var details = false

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
                round("Выключить", "power") { act { store.shutdown(vm) } }
            }
            if !store.isLocked(vm) {
                if vm.isWindows { programs }
                Problems(session: session, vm: vm).font(.callout)
                HStack {
                    if vm.isWindows { Menu("Программы") { ForEach(store.apps(vm)) { app in Button(app.name) { act { store.launch(app, vm) } } } }.disabled(store.apps(vm).isEmpty) }
                    Menu(session.mode.simple) {
                        ForEach(ViewMode.allCases.filter { vm.isWindows || $0 != .coherence }, id: \.self) { mode in
                            Toggle(mode.simple, isOn: Binding(get: { session.mode == mode }, set: { _ in act { store.setMode(mode, vm) } }))
                        }
                    }
                    Menu("Ещё") {
                        Button("Снимок экрана") { act { store.screenshot(vm) } }
                        Button("Сделать снимок диска") { act { Task { await store.snapshot("-c", Store.stamp(), vm) } } }
                        if vm.backup != nil { Button("Сделать резервную копию") { act { store.backups.create(vm) } } }
                        if vm.isWindows { Button("Перезапустить агент") { session.restartAgent() }.disabled(!session.agentConnected) }
                    }
                }.controlSize(.small)
            }
            Button { details.toggle() } label: {
                HStack { Text("Подробнее"); Spacer(); Image(systemName: "chevron.right").rotationEffect(.degrees(details ? 90 : 0)) }.foregroundStyle(.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).font(.callout).accessibilityValue(details ? "Открыто" : "Закрыто")
            if details { state(session) }
        }
        .padding(12).background(Card())
    }

    private var programs: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(store.home(vm, 8)) { app in
                tile(app.name, store.icon(app, vm).map(Image.init(nsImage:)) ?? Image(systemName: "app.dashed")) { store.launch(app, vm) }
            }
        }
    }

    @ViewBuilder private func state(_ session: Session) -> some View {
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
                row("Связь с Windows", session.agentConnected ? String(localized: "Есть") : String(localized: "Нет"), session.agentConnected)
                if session.agentConnected {
                    row("Буфер обмена", clipboard, session.clipboardState == .ready)
                    if !vm.shares.isEmpty { row("Общие папки", session.foldersReady ? String(localized: "Подключены") : String(localized: "Не подключены"), session.foldersReady) }
                }
            }
        }.font(.callout)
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
    private func tile(_ name: String, _ icon: Image, _ work: @escaping () -> Void) -> some View { ProgramTile(name: name, icon: icon, open: work) }
}

private struct ProgramTile: View {
    let name: String, icon: Image, open: () -> Void
    @State private var hover = false
    var body: some View {
        Button { act(open) } label: {
            VStack(spacing: 4) {
                icon.resizable().scaledToFit().frame(width: 32, height: 32)
                Text(name).font(.caption).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 7).padding(.horizontal, 3)
            .background(.quaternary.opacity(hover ? 0.9 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(name)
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
    /// Состояние сеанса обновляется раз в пару секунд, поэтому отдельный таймер не нужен.
    var body: some View {
        if session.agentIsOld() {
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

extension Session {
    var accelerated: Bool { graphics == "3D" || (!vm.isWindows && uses3D) }
    func agentIsOld(now: Date = .now) -> Bool {
        guard agentConnected, !diskVersion.isEmpty, agentVersion != diskVersion, let connectedAt else { return false }
        return now.timeIntervalSince(connectedAt) > 150
    }
    func restartAgent() { ask(["t": "restart"]) }
    func updateAgent() { ask(["t": "restart", "update": true]) }
}

// MARK: Отчёт

extension Store {
    /// Файлы отчёта, уже без личных данных.
    func report() async -> [String: String] {
        for session in sessions.values where session.agentConnected { session.ask(["t": "report"]) }
        if sessions.values.contains(where: \.agentConnected) { try? await Task.sleep(for: .seconds(2)) }
        let info = Bundle.main.infoDictionary ?? [:], os = ProcessInfo.processInfo.operatingSystemVersion
        let space = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        var text = """
        Okno \(info["CFBundleShortVersionString"] ?? "?")
        macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(Self.model), \(Host.totalCores) cores (\(Host.performanceCores) P), \(Host.memoryGB) GB, free disk \((space ?? 0) >> 30) GB
        engine 3D: \(Engine3D.bundled != nil), Samba: \(SharedFolderServer.isAvailable), language: \(Bundle.main.preferredLocalizations.first ?? "")


        """
        var logs: [String: String] = [:]
        for (i, vm) in vms.enumerated() {
            text += Diagnostics.summary(vm, number: i + 1, state: "\(state(vm))")
            text += "disk used = \(diskUsage(vm) >> 20) MB\n"
            if let s = sessions[vm.id] {
                text += "agent = \(s.agentConnected ? s.agentVersion.isEmpty ? "old" : s.agentVersion : "-"), on disk \(s.diskVersion)\nwindows = \(s.guestBuild)\ngraphics = \(s.graphics)\nfolders = \(s.foldersReady)\nframes = \(s.frames)\n"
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
