import AppKit
import OknoCore
import SwiftUI

/// Обновление Okno: проверка выпусков на GitHub, загрузка и замена программы.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    enum Step {
        case checking, current, found(Release), downloading(Release, Int64), ready(Release, URL), installing
        case blocked(Release, AppReplacement.Obstacle), failed(String, Release?)
    }
    @Published private(set) var step = Step.checking
    @Published var automatic: Bool { didSet { UserDefaults.standard.set(automatic, forKey: "updateCheck") } }
    let current = Version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? Version("0")!
    let source = ReleaseSource()
    private let app = Bundle.main.bundleURL
    private var window: NSWindow?
    private var work: Task<Void, Never>?
    private var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "okno").update") }

    private init() { automatic = UserDefaults.standard.object(forKey: "updateCheck") as? Bool ?? true }

    /// Раз в день, без окна, если новостей нет.
    func start() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        checkQuietly()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.checkQuietly() } }
    }
    private func checkQuietly() {
        let defaults = UserDefaults.standard
        guard automatic, work == nil, window?.isVisible != true, Date().timeIntervalSince1970 - defaults.double(forKey: "updateChecked") > 86400 else { return }
        work = Task {
            defer { work = nil }
            guard let release = try? await Release.newest(source) else { return }
            defaults.set(Date().timeIntervalSince1970, forKey: "updateChecked")
            guard release.version > current, defaults.string(forKey: "updateLater") != release.version.description else { return }
            found(release)
            show(front: false)   // человек может работать в Windows
            // Только для проверок на этом же Mac.
            if source.isTest, ProcessInfo.processInfo.environment["OKNO_UPDATE_NOW"] != nil { DispatchQueue.main.async { self.download(release, thenInstall: true) } }
        }
    }

    func check() {
        show()
        switch step {
        case .installing, .ready: return   // скачанное не выбрасываем
        default: break
        }
        guard work == nil else { return }
        step = .checking
        work = Task {
            defer { work = nil }
            do {
                let release = try await Release.newest(source)
                try Task.checkCancellation()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updateChecked")
                if let release, release.version > current { found(release) } else { step = .current }
            } catch { if !Task.isCancelled { step = .failed(error.localizedDescription, nil) } }
        }
    }
    private func found(_ release: Release) {
        step = AppReplacement.obstacle(for: app).map { .blocked(release, $0) } ?? .found(release)
    }

    func download(_ release: Release, thenInstall: Bool = false) {
        guard work == nil || thenInstall else { return }
        step = .downloading(release, 0)
        let folder = folder, source = source
        work = Task {
            defer { work = nil }
            do {
                let file = try await release.download(to: folder, source: source) { done in
                    Task { @MainActor in if case .downloading = self.step { self.step = .downloading(release, done) } }
                }
                step = .ready(release, file)
                if thenInstall { DispatchQueue.main.async { self.install(release, file) } }
            } catch {
                if Task.isCancelled { step = .found(release) } else { step = .failed(error.localizedDescription, release) }
            }
        }
    }
    func cancel() { work?.cancel() }

    /// Пока Windows работает или стоит на паузе, Okno закрывать нельзя.
    var machinesRunning: Bool { AppDelegate.store.map { $0.hasRunning || $0.isBusy } == true }

    func install(_ release: Release, _ file: URL) {
        guard work == nil, !machinesRunning else { objectWillChange.send(); return }
        step = .installing
        let app = app
        work = Task {
            defer { work = nil }
            do {
                let old = try await Task.detached { try AppReplacement.install(image: file, over: app, version: release.version) }.value
                // Машину могли запустить, пока шла проверка.
                guard !machinesRunning else {
                    try AppReplacement.undo(old, app: app)
                    step = .ready(release, file)
                    return
                }
                do { try AppReplacement.relaunch(app, staging: old) } catch { try AppReplacement.undo(old, app: app); throw error }
                try? FileManager.default.removeItem(at: folder)
                NSApp.terminate(nil)
            } catch { step = .failed(error.localizedDescription, release) }
        }
    }

    func later(_ release: Release) {
        UserDefaults.standard.set(release.version.description, forKey: "updateLater")
        close()
    }
    func close() { window?.orderOut(nil) }

    private func show(front: Bool = true) {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: UpdateView(updater: self)))
            new.styleMask = [.titled, .closable]
            new.title = String(localized: "Обновление Okno")
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        if front { NSApp.activate(); window?.makeKeyAndOrderFront(nil) } else { window?.orderFront(nil) }
    }
}

struct UpdateCommands: View {
    @ObservedObject private var updater = Updater.shared
    var body: some View {
        Button("Проверить обновления…") { updater.check() }
        Toggle("Проверять обновления раз в день", isOn: $updater.automatic)
    }
}

struct UpdateView: View {
    @ObservedObject var updater: Updater
    // Чтобы кнопка ожила, как только машины выключатся.
    @State private var tick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    title.font(.title3.weight(.semibold))
                    Text("Сейчас установлена версия \(updater.current.description)").foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(20)
        .frame(width: 480)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in tick += 1 }
    }

    private var title: Text {
        switch updater.step {
        case .checking: Text("Ищу новую версию…")
        case .current: Text("У вас последняя версия")
        case .found(let r), .blocked(let r, _): Text("Вышла версия \(r.version.description)")
        case .downloading(let r, _): Text("Скачиваю версию \(r.version.description)")
        case .ready(let r, _): Text("Версия \(r.version.description) готова к установке")
        case .installing: Text("Устанавливаю…")
        case .failed: Text("Обновить не получилось")
        }
    }

    @ViewBuilder private var content: some View {
        switch updater.step {
        case .checking, .installing:
            ProgressView().controlSize(.small)
        case .current:
            buttons { Button("Закрыть") { updater.close() }.keyboardShortcut(.defaultAction) }
        case .found(let release):
            notes(release)
            Text("Машины и настройки сохранятся. После обновления macOS может снова спросить доступ к папкам и микрофону: у выпусков Okno нет постоянной подписи разработчика.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Позже") { updater.later(release) }.keyboardShortcut(.cancelAction)
                Button("Скачать, \(release.size.formatted(.byteCount(style: .file)))") { updater.download(release) }.keyboardShortcut(.defaultAction)
            }
        case .downloading(let release, let done):
            ProgressView(value: Double(min(done, release.size)), total: Double(release.size)) {} currentValueLabel: {
                Text("\(done.formatted(.byteCount(style: .file))) из \(release.size.formatted(.byteCount(style: .file)))").monospacedDigit()
            }
            buttons { Button("Отмена") { updater.cancel() }.keyboardShortcut(.cancelAction) }
        case .ready(let release, let file):
            let busy = updater.machinesRunning
            Text(busy ? "Сначала завершите работу Windows: на паузе она тоже считается включённой. Обновление уже скачано и подождёт, это окно можно закрыть."
                      : "Okno закроется, обновится и откроется снова.").id(tick)
                .fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Позже") { updater.close() }.keyboardShortcut(.cancelAction)
                Button("Установить и перезапустить") { updater.install(release, file) }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        case .blocked(let release, let obstacle):
            notes(release)
            reason(obstacle).fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Позже") { updater.later(release) }.keyboardShortcut(.cancelAction)
                Button("Открыть страницу загрузки") { NSWorkspace.shared.open(release.page) }.keyboardShortcut(.defaultAction)
            }
        case .failed(let text, let release):
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Открыть страницу загрузки") { NSWorkspace.shared.open(release?.page ?? updater.source.page) }
                Button("Повторить") { if let release { updater.download(release) } else { updater.check() } }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func reason(_ obstacle: AppReplacement.Obstacle) -> Text {
        switch obstacle {
        case .translocated: Text("macOS запустила Okno из временной папки. Перенесите Okno в «Программы» и откройте оттуда, тогда обновления будут ставиться сами.")
        case .readOnlyDisk: Text("Okno запущено прямо с образа диска. Перетащите его в «Программы» и откройте оттуда, тогда обновления будут ставиться сами.")
        case .noAccess: Text("У вас нет права менять папку, где лежит Okno. Скачайте новую версию и замените программу сами: macOS спросит пароль администратора.")
        }
    }

    private func notes(_ release: Release) -> some View {
        ScrollView {
            Text((try? AttributedString(markdown: release.notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(release.notes))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .frame(height: 190)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
    private func buttons<B: View>(@ViewBuilder _ content: () -> B) -> some View {
        HStack { Spacer(); content() }
    }
}
