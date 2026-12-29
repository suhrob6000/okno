// Рисует фон окна установщика: стрелка из стёкол Okno ведёт к папке «Программы».
// swift background.swift <папка> — кладёт туда background.tiff (обычный и Retina).
import AppKit
let W: CGFloat = 720, H: CGFloat = 460
func color(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a) }
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ c: NSColor, _ align: NSTextAlignment = .left) {
    let p = NSMutableParagraphStyle(); p.alignment = align; p.lineSpacing = 2
    (s as NSString).draw(with: NSRect(x: x, y: y, width: width, height: 80), options: [.usesLineFragmentOrigin],
                         attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: p])
}
func draw() {
    // Сверху темнее — под белый заголовок, ниже светлее: подписи значков поверх картинки Finder пишет чёрным.
    NSGradient(colorsAndLocations: (color(16, 104, 146), 0), (color(30, 134, 174), 0.4), (color(66, 176, 210), 0.78), (color(66, 176, 210), 1))!
        .draw(from: NSPoint(x: 0, y: 0), to: NSPoint(x: 0, y: 326), options: [.drawsAfterEndingLocation])
    // Мягкий свет под значками отделяет их от фона.
    for x in [200, 520] as [CGFloat] {
        NSGradient(starting: color(255, 255, 255, 0.26), ending: color(255, 255, 255, 0))!
            .draw(fromCenter: NSPoint(x: x, y: 182), radius: 30, toCenter: NSPoint(x: x, y: 182), radius: 118, options: [])
    }
    // Стрелка из таких же стёкол, как на значке.
    let side: CGFloat = 15, step: CGFloat = 19, left: CGFloat = 360 - step * 3 + 2, middle: CGFloat = 182
    for (column, row) in [(0, 0), (1, 0), (2, 0), (3, 0), (4, 0), (5, 0), (4, -1), (4, 1), (3, -2), (3, 2)] {
        color(255, 255, 255, 0.35 + 0.13 * CGFloat(column)).setFill()
        NSBezierPath(roundedRect: NSRect(x: left + CGFloat(column) * step, y: middle - side / 2 + CGFloat(row) * step, width: side, height: side), xRadius: 3.5, yRadius: 3.5).fill()
    }
    text("Перетащите Okno в «Программы»", 0, 34, W, 24, .semibold, .white, .center)
    // Первый запуск: программа без проверки Apple.
    color(8, 42, 82).setFill(); NSRect(x: 0, y: 326, width: W, height: H - 326).fill()
    text("При первом запуске macOS попросит подтверждение", 40, 344, W - 80, 13, .semibold, .white)
    for (i, s) in ["Откройте Okno и нажмите\n«Готово»", "Системные настройки →\nКонфиденциальность\nи безопасность", "Внизу страницы нажмите\n«Всё равно открыть»"].enumerated() {
        let x = 40 + CGFloat(i) * 220
        text("\(i + 1)", x, 374, 20, 22, .bold, color(110, 205, 236))
        text(s, x + 24, 376, 190, 13, .regular, color(214, 232, 244))
    }
}
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
var reps: [NSBitmapImageRep] = []
for k in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W) * k, pixelsHigh: Int(H) * k, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    rep.size = NSSize(width: W, height: H)
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    g.cgContext.translateBy(x: 0, y: H); g.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
    draw()
    reps.append(rep)
}
try! NSBitmapImageRep.tiffRepresentationOfImageReps(in: reps, using: .lzw, factor: 0)!.write(to: out.appendingPathComponent("background.tiff"))
if CommandLine.arguments.contains("--png") { try! reps[1].representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("background.png")) }
