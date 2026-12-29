import AppKit
import OknoCore

/// Когда Mac не хватает памяти, предлагает поставить Windows на паузу или завершить её работу. Сам ничего не останавливает.
/// Забирать память у работающей Windows через virtio-balloon пробовали: драйвер её отдаёт, но QEMU на macOS не возвращает её системе.
@MainActor
final class MemoryGuard {
    private weak var store: Store?
    private var source: DispatchSourceMemoryPressure?
    private var pressed = false
    private var offered = Date.distantPast

    func start(_ store: Store) {
        self.store = store
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { if let self, let data = self.source?.data { self.changed(!data.contains(.normal)) } } }
        source.resume()
        self.source = source
    }

    func changed(_ pressed: Bool) {
        debugLog("memory pressure \(pressed)")
        self.pressed = pressed
        guard pressed else { return }
        // Короткий всплеск проходит сам; не чаще раза в полчаса.
        Task {
            try? await Task.sleep(for: .seconds(20))
            guard self.pressed, Date().timeIntervalSince(offered) > 1800, let store,
                  let vm = store.vms.first(where: { store.state($0) == .running && !$0.installing }) else { return }
            offered = Date()
            Toasts.shared.offerRelief(vm)
        }
    }
}
