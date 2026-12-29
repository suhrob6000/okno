import AppKit
import Metal
import OknoCore

/// Память об одном окне Windows. На экране Windows закрытая часть окна не видна вовсе, а в Mission Control
/// и Stage Manager окна стоят порознь. Поэтому помним, как закрытая часть выглядела, пока её было видно.
@MainActor
final class Still {
    private(set) var image: MTLTexture?
    /// Свежая копия: сообщение о новом окне приходит чуть позже кадра с ним, поэтому копию проверяем временем.
    private var fresh: (texture: MTLTexture, at: TimeInterval)?
    private var changed: TimeInterval = 0, seen = -1
    private static let pause = 0.25

    /// Окно или те, что над ним, сдвинулись.
    func disturb(at now: TimeInterval) { changed = now; fresh = nil; seen = -1 }

    /// Возвращает true, если картинка обновилась.
    func keep(_ rect: CGRect, covers: [CGRect], from framebuffer: Framebuffer, at now: TimeInterval, frame: Int) -> Bool {
        var updated = false
        if let f = fresh, now - f.at >= Self.pause { image = f.texture; fresh = nil; updated = true }
        guard fresh == nil, frame != seen, now - changed >= Self.pause, let source = framebuffer.texture else { return updated }
        let whole = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        // Вокруг окон Windows рисует тень: запоминать её на соседних окнах незачем.
        let shade = CGFloat(source.width) / 60
        let parts = GuestDesktop.visible(rect.intersection(whole), under: covers.map { $0.insetBy(dx: -shade, dy: -shade) })
        // Пока окно не видели целиком, часть картинки была бы пустой.
        guard !parts.isEmpty, image != nil || covers.isEmpty, let new = blank(like: source, rect), let buffer = framebuffer.queue.makeCommandBuffer(), let encoder = buffer.makeBlitCommandEncoder() else { return updated }
        if let image, image.pixelFormat == new.pixelFormat, parts != [rect] {
            encoder.copy(from: image, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: min(image.width, new.width), height: min(image.height, new.height), depth: 1),
                         to: new, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        }
        for p in parts {
            let x = Int(p.minX), y = Int(p.minY), dx = x - Int(rect.minX), dy = y - Int(rect.minY)
            let w = min(Int(p.width), new.width - dx), h = min(Int(p.height), new.height - dy)
            guard w > 0, h > 0, dx >= 0, dy >= 0 else { continue }
            encoder.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0), sourceSize: MTLSize(width: w, height: h, depth: 1),
                         to: new, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: dx, y: dy, z: 0))
        }
        encoder.endEncoding()
        buffer.commit()
        fresh = (new, now)
        seen = frame
        return updated
    }

    /// Окно, которого Okno ещё не видел или давно не видел целиком: Windows нарисовала его отдельно.
    func take(_ picture: CGImage, for rect: CGRect, like source: MTLTexture, device: MTLDevice) {
        guard let new = blank(like: source, rect, shared: true) else { return }
        let w = new.width, h = new.height
        let order: CGImageAlphaInfo = .noneSkipFirst, rgba = source.pixelFormat == .rgba8Unorm
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: rgba ? CGImageAlphaInfo.noneSkipLast.rawValue : order.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = context.data else { return }
        new.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: context.bytesPerRow)
        image = new
    }

    private func blank(like source: MTLTexture, _ rect: CGRect, shared: Bool = false) -> MTLTexture? {
        guard rect.width >= 1, rect.height >= 1, rect.width <= 16384, rect.height <= 16384 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: Int(rect.width), height: Int(rect.height), mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = shared ? .shared : .private
        return source.device.makeTexture(descriptor: d)
    }
}
