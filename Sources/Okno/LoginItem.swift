import AppKit
import OknoCore
import ServiceManagement

/// Запуск Okno при входе в Mac. Список таких программ ведёт macOS: выключить можно и в её настройках.
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()
    @Published private(set) var status = SMAppService.mainApp.status
    var on: Bool { status == .enabled || status == .requiresApproval }
    var note: String? { status == .requiresApproval ? String(localized: "Разрешите запуск: Системные настройки → Основные → Объекты входа") : nil }

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.status = SMAppService.mainApp.status }
        }
    }
    func set(_ on: Bool, failed: (String) -> Void) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { failed(String(localized: "macOS не изменила запуск при входе: \(error.localizedDescription)")) }
        status = SMAppService.mainApp.status
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
