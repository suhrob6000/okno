import Foundation
import OknoCore

enum Host {
    static let totalCores = ProcessInfo.processInfo.processorCount
    static let memoryGB = Int(ProcessInfo.processInfo.physicalMemory >> 30)
    static let performanceCores: Int = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0 ? Int(value) : totalCores / 2
    }()

    /// Доля памяти, которую macOS может отдать прямо сейчас.
    static var freeMemoryPercent: Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_level", &value, &size, nil, 0) == 0 ? Int(value) : 100
    }
    static let resources = HostResources(totalCores: totalCores, performanceCores: performanceCores, memoryGB: memoryGB)
    /// Профили прежних версий значили другое. Ядра и память машины не меняем, а название показываем честное.
    static func honest(_ vm: VMConfig) -> VMConfig {
        guard vm.profile != .auto, let r = vm.profile.resources(resources), r != (vm.cpus, vm.memoryGB) else { return vm }
        var new = vm
        new.profile = .custom
        return new
    }

    static func apply(_ profile: Profile, to vm: inout VMConfig) {
        vm.profile = profile
        if let r = profile.resources(resources) {
            vm.cpus = r.cpus
            vm.memoryGB = r.memoryGB
        }
    }
}

extension Profile {
    var title: String {
        switch self {
        case .eco: String(localized: "Экономичный")
        case .balanced: String(localized: "Офисный")
        case .performance: String(localized: "Производительный")
        case .maximum: String(localized: "Максимальный")
        case .auto: String(localized: "Автоматический")
        case .custom: String(localized: "Своё")
        }
    }
}

extension ViewMode {
    var title: String {
        switch self {
        case .window: String(localized: "Окно")
        case .fullscreen: String(localized: "Полный экран")
        case .coherence: "Coherence"
        case .picture: String(localized: "Картинка в картинке")
        }
    }
    var icon: String {
        switch self {
        case .window: "macwindow"
        case .fullscreen: "arrow.up.left.and.arrow.down.right"
        case .coherence: "macwindow.on.rectangle"
        case .picture: "pip"
        }
    }
}

extension CloseAction {
    var title: String {
        switch self {
        case .keep: String(localized: "Оставить работать")
        case .pause: String(localized: "Поставить на паузу")
        case .shutdown: String(localized: "Завершить работу Windows")
        }
    }
}
