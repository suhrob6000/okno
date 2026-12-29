import Foundation

/// Экраны Mac, на которых Coherence показывает окна Windows. Для Windows это один большой монитор:
/// драйвер второго не умеет, поэтому границы экранов соблюдает агент.
public struct CoherenceArea: Equatable, Sendable {
    public struct Screen: Equatable, Sendable {
        /// Весь экран и его часть без строки меню и Dock; начало координат снизу, как в macOS.
        public var frame: CGRect, visible: CGRect
        public init(frame: CGRect, visible: CGRect) { self.frame = frame; self.visible = visible }
    }
    public private(set) var screens: [Screen]
    /// На главном экране появляются новые окна.
    public private(set) var main: Screen
    public let frame: CGRect

    /// Больший кадр видеокарта не рисует или рисует слишком медленно.
    static let limit = 16384.0, pixels = 40_000_000.0

    public init(screens: [Screen], main: Screen, k: Double, all: Bool = true) {
        let union = screens.reduce(main.frame) { $0.union($1.frame) }
        let fits = max(union.width, union.height) * k <= Self.limit && union.width * union.height * k * k <= Self.pixels
        self.main = main
        self.screens = all && fits && !screens.isEmpty ? screens : [main]
        frame = self.screens.count > 1 ? union : main.frame
    }

    /// Отступы рабочей области Windows от краёв её монитора в её пикселях: слева, сверху, справа, снизу.
    public func insets(k: Double) -> [Int] {
        let v = main.visible
        return [v.minX - frame.minX, frame.maxY - v.maxY, frame.maxX - v.maxX, v.minY - frame.minY].map { Int(($0 * k).rounded()) }
    }
    /// Рабочие области всех экранов в пикселях Windows: x, y, ширина, высота; первой идёт главная.
    public func zones(k: Double) -> [[Int]] {
        guard screens.count > 1 else { return [] }
        return ([main] + screens.filter { $0 != main }).map {
            [$0.visible.minX - frame.minX, frame.maxY - $0.visible.maxY, $0.visible.width, $0.visible.height].map { Int(($0 * k).rounded()) }
        }
    }
}
