import Darwin
import Foundation

/// Следит за процессами, которые рисуют Windows на видеокарте Mac. Главный QEMU запускает один раз, а тот заводит по процессу
/// на каждую программу Windows. Программа свою потерю переживает сама. Рабочий стол (dwm.exe) зависает, пока его не перезапустят,
/// а без главного процесса картинку вернёт только перезапуск машины.
public struct RenderServerWatch: Sendable {
    public struct State: Equatable, Sendable {
        public var running: Bool, desktop: Bool
        public init(running: Bool, desktop: Bool) { self.running = running; self.desktop = desktop }
    }
    public enum Loss: Sendable { case desktop, everything }
    private var running = false, desktop = false, missing = 0
    public init() {}

    /// О каждой потере сообщает один раз.
    public mutating func check(_ now: State) -> Loss? {
        defer { running = now.running }
        guard now.running else { desktop = false; missing = 0; return running ? .everything : nil }
        if now.desktop { desktop = true; missing = 0; return nil }
        guard desktop else { return nil }
        // Windows и сама иногда перезапускает рабочий стол: даём ей время до следующей проверки.
        missing += 1
        guard missing >= 2 else { return nil }
        desktop = false; missing = 0
        return .desktop
    }

    public static func state(under qemu: Int32) -> State {
        guard let main = children(of: qemu).first(where: { arguments($0).first?.hasSuffix("/render-server") == true }) else { return State(running: false, desktop: false) }
        return State(running: true, desktop: children(of: main).contains { arguments($0).last?.lowercased() == "dwm.exe" })
    }

    static func children(of pid: Int32) -> [Int32] {
        var list = [Int32](repeating: 0, count: 2048)
        let n = proc_listchildpids(pid, &list, Int32(list.count * MemoryLayout<Int32>.size))
        return n > 0 ? list.prefix(Int(n)).filter { $0 > 0 } : []
    }
    /// Путь и параметры процесса.
    static func arguments(_ pid: Int32) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &data, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = data.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // Число параметров, путь программы, нули до выравнивания, затем параметры.
        let rest = data[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, omittingEmptySubsequences: false).prefix(max(0, count)).map { String(decoding: $0, as: UTF8.self) }
    }
}
