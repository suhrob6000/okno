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

    /// Части прямоугольника, которые не закрыты другими.
    public static func visible(_ rect: CGRect, under covers: [CGRect]) -> [CGRect] {
        guard rect.width >= 1, rect.height >= 1 else { return [] }
        return covers.reduce([rect]) { parts, cover in
            parts.flatMap { p -> [CGRect] in
                let c = p.intersection(cover)
                guard !c.isNull, c.width > 0, c.height > 0 else { return [p] }
                return [CGRect(x: p.minX, y: p.minY, width: p.width, height: c.minY - p.minY), CGRect(x: p.minX, y: c.maxY, width: p.width, height: p.maxY - c.maxY),
                        CGRect(x: p.minX, y: c.minY, width: c.minX - p.minX, height: c.height), CGRect(x: c.maxX, y: c.minY, width: p.maxX - c.maxX, height: c.height)]
                    .filter { $0.width > 0 && $0.height > 0 }
            }
        }
    }
    /// Чем закрыто каждое окно: видимые части окон над ним.
    public var covers: [Int: [CGRect]] {
        var above: [CGRect] = [], result: [Int: [CGRect]] = [:]
        for w in windows where !w.minimized {
            result[w.id] = above.filter { $0.intersects(w.rect) }
            above.append(w.rect)
        }
        return result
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
