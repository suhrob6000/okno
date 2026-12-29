import Foundation

/// Сочетание клавиш, которое Okno слышит из любой программы Mac.
public struct HotKey: Codable, Hashable, Sendable {
    public var code: UInt32
    /// Биты Carbon: ⌘ 256, ⇧ 512, ⌥ 2048, ⌃ 4096.
    public var modifiers: UInt32
    /// Подпись клавиши на момент выбора, например «W».
    public var label: String
    public init(code: UInt32, modifiers: UInt32, label: String) { self.code = code; self.modifiers = modifiers; self.label = label }

    public var title: String {
        [(4096, "⌃"), (2048, "⌥"), (512, "⇧"), (256, "⌘")].filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + label
    }
    /// Без ⌘ или ⌃ сочетание отняло бы у всех программ обычный набор текста.
    public var isAllowed: Bool { modifiers & (256 | 4096) != 0 && !label.isEmpty }
}

public enum HotAction: String, CaseIterable, Codable, Sendable {
    case show, pause, app1, app2, app3

    /// Какую по счёту закреплённую программу открыть.
    public var app: Int? { switch self { case .app1: 0; case .app2: 1; case .app3: 2; default: nil } }
    public var standard: HotKey {
        let all: UInt32 = 4096 | 2048 | 256
        switch self {
        case .show: return HotKey(code: 13, modifiers: all, label: "W")
        case .pause: return HotKey(code: 35, modifiers: all, label: "P")
        case .app1: return HotKey(code: 18, modifiers: all, label: "1")
        case .app2: return HotKey(code: 19, modifiers: all, label: "2")
        case .app3: return HotKey(code: 20, modifiers: all, label: "3")
        }
    }
}

/// Что выбрал человек: нет записи — стандартное сочетание, пустая запись — выключено.
public struct HotKeyMap: Codable, Equatable, Sendable {
    private var chosen: [String: HotKey?] = [:]
    public init() {}
    public subscript(action: HotAction) -> HotKey? {
        get { chosen[action.rawValue] ?? action.standard }
        set {
            chosen.updateValue(newValue, forKey: action.rawValue)
            // Одно сочетание — одно действие.
            guard let newValue else { return }
            for other in HotAction.allCases where other != action && self[other].map({ $0.code == newValue.code && $0.modifiers == newValue.modifiers }) == true {
                chosen.updateValue(nil, forKey: other.rawValue)
            }
        }
    }
    public mutating func reset() { chosen = [:] }
}
