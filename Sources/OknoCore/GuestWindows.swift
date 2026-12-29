import CoreGraphics
import Foundation

/// Окно программы Windows, как его описал агент. Координаты — пиксели экрана Windows, начало слева сверху.
public struct GuestWindow: Equatable, Sendable, Identifiable {
    public let id: Int
    /// Меню, подсказка, список: без места в Mission Control и списке окон.
    public let popup: Bool
    public let minimized, maximized: Bool
    /// Видимая часть.
    public let rect: CGRect
    /// Вместе с невидимой рамкой, за которую окно растягивают.
    public let outer: CGRect
    public let title: String
}

/// Все окна Windows сверху вниз.
public struct GuestDesktop: Equatable, Sendable {
    public var windows: [GuestWindow]
    public var front: Int

    /// scale переводит размеры Windows в пиксели кадра: они расходятся, пока меняется разрешение.
    public init?(_ m: [String: Any], frame: CGSize) {
        func n(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        guard let list = m["list"] as? [[Any]], let w = n(m["w"]), let h = n(m["h"]), w > 0, h > 0 else { return nil }
        let kx = frame.width / w, ky = frame.height / h
        front = (m["front"] as? NSNumber)?.intValue ?? 0
        windows = list.compactMap { i in
            guard i.count == 11, let id = (i[0] as? NSNumber)?.intValue, let flags = (i[1] as? NSNumber)?.intValue, let title = i[10] as? String else { return nil }
            let v = i[2..<10].compactMap(n)
            guard v.count == 8 else { return nil }
            return GuestWindow(id: id, popup: flags & 1 != 0, minimized: flags & 2 != 0, maximized: flags & 4 != 0,
                               rect: CGRect(x: v[0] * kx, y: v[1] * ky, width: v[2] * kx, height: v[3] * ky),
                               outer: CGRect(x: v[4] * kx, y: v[5] * ky, width: v[6] * kx, height: v[7] * ky), title: title)
        }
    }

    /// Место на экране Mac (начало снизу) для прямоугольника Windows; k — пикселей Windows в одной точке.
    public static func place(_ r: CGRect, on screen: CGRect, k: CGFloat) -> CGRect {
        CGRect(x: screen.minX + r.minX / k, y: screen.maxY - r.maxY / k, width: r.width / k, height: r.height / k)
    }
    /// Точка Windows под точкой экрана Mac (начало снизу); за край экрана не выходит.
    public static func point(_ p: CGPoint, on screen: CGRect, k: CGFloat, frame: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, (p.x - screen.minX) * k), frame.width - 1), y: min(max(0, (screen.maxY - p.y) * k), frame.height - 1))
    }
}
