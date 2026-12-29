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

    static func apply(_ profile: Profile, to vm: inout VMConfig) {
        vm.profile = profile
        if let r = profile.resources(performanceCores: performanceCores, totalCores: totalCores, hostMemoryGB: memoryGB) {
            vm.cpus = r.cpus
            vm.memoryGB = r.memoryGB
        }
    }
}

extension Profile {
    var title: String {
        switch self {
        case .eco: "Экономия"
        case .balanced: "Баланс"
        case .performance: "Максимум"
        case .custom: "Своё"
        }
    }
}

extension ViewMode {
    var title: String {
        switch self {
        case .window: "Окно"
        case .fullscreen: "Полный экран"
        case .coherence: "Coherence"
        case .picture: "Картинка в картинке"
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
        case .keep: "Оставить работать"
        case .pause: "Поставить на паузу"
        case .shutdown: "Завершить работу Windows"
        }
    }
}
