import Foundation

/// Возможности этого Mac, от которых зависят профили.
public struct HostResources: Sendable {
    public var totalCores, performanceCores, memoryGB: Int
    public init(totalCores: Int, performanceCores: Int, memoryGB: Int) {
        self.totalCores = totalCores; self.performanceCores = performanceCores; self.memoryGB = memoryGB
    }
    /// 8 — предел контроллера прерываний GICv2 в QEMU; два ядра остаются Mac.
    public var maxCores: Int { min(8, max(2, totalCores - 2)) }
    /// Mac с 16 ГБ отдаёт машине не больше 10.
    public var maxMemory: Int { max(4, memoryGB * 5 / 8) }
    /// Память на этот запуск, когда Mac уже занят: оставляем ему гигабайт, но машину урезаем не больше чем на два.
    /// freePercent — сколько памяти macOS считает доступной.
    public func fit(_ wanted: Int, freePercent: Int) -> Int {
        let free = memoryGB * min(100, max(0, freePercent)) / 100
        return min(wanted, max(4, wanted - 2, free - 1))
    }
}

public enum Profile: String, Codable, CaseIterable, Sendable {
    // balanced и performance были и в прежних версиях, поэтому их имена в файле не меняются.
    case eco, balanced, performance, maximum, auto, custom

    /// Незнакомый профиль из другой версии Okno не должен прятать машину.
    public init(from decoder: Decoder) throws {
        self = Profile(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .custom
    }

    /// Ядра и память в ГБ для этого Mac; у «своих» значений и у автоматических без истории ответа нет.
    public func resources(_ host: HostResources) -> (cpus: Int, memoryGB: Int)? {
        let wanted: (Int, Int)
        switch self {
        case .eco: wanted = (2, 4)
        case .balanced: wanted = (4, 6)
        case .performance: wanted = (6, 8)
        case .maximum: wanted = (8, 10)
        case .auto: wanted = (max(4, host.performanceCores), min(8, host.memoryGB * 3 / 8))
        case .custom: return nil
        }
        return (min(host.maxCores, wanted.0), min(host.maxMemory, max(4, wanted.1)))
    }
}

/// Нагрузка Windows за один сеанс.
public struct LoadRecord: Sendable, Equatable {
    private var cpu = [Int](repeating: 0, count: 101), memory: [Int: Int] = [:]   // память шагом 0,25 ГБ
    public private(set) var count = 0
    public init() {}
    public mutating func add(cpu value: Int, usedGB: Double) {
        guard usedGB > 0 else { return }
        cpu[min(100, max(0, value))] += 1
        memory[Int((usedGB * 4).rounded(.up)), default: 0] += 1
        count += 1
    }
    private static func high(_ pairs: [(Int, Int)], _ share: Double) -> Int {
        let need = Double(pairs.reduce(0) { $0 + $1.1 }) * share
        var seen = 0
        for (value, n) in pairs { seen += n; if Double(seen) >= need { return value } }
        return pairs.last?.0 ?? 0
    }
    /// Ниже этих значений нагрузка была 95 % времени.
    public var busyCPU: Int { Self.high(cpu.enumerated().map { ($0.offset, $0.element) }, 0.95) }
    public var busyMemoryGB: Double { Double(Self.high(memory.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }, 0.95)) / 4 }

    /// Ядра и память для следующего запуска. Растём сразу, уменьшаем по шагу: один тихий день ничего не значит.
    public func next(cpus: Int, memoryGB: Int, host: HostResources) -> (cpus: Int, memoryGB: Int) {
        guard count >= 150 else { return (cpus, memoryGB) }   // меньше пяти минут — не показатель
        var cores = cpus
        if busyCPU > 80 { cores += 2 } else if busyCPU < 25 { cores -= 1 }
        // Четверть памяти оставляем Windows под кэш диска.
        let wanted = Int((busyMemoryGB / 0.75).rounded(.up))
        let memory = wanted > memoryGB ? wanted : wanted < memoryGB - 1 ? memoryGB - 1 : memoryGB
        return (min(host.maxCores, max(min(4, host.maxCores), cores)), min(host.maxMemory, max(4, memory)))
    }
}
