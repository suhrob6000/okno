// Рисует AppIcon.icns: светлое окно с четырьмя стёклами на синем фоне.
// С аргументом StartIcon — значок «Пуск»: синие стёкла на светлом.
import AppKit
let name = CommandLine.arguments.dropFirst().first ?? "AppIcon", start = name == "StartIcon"
let set = URL(fileURLWithPath: name + ".iconset")
try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (size, part) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"),
                     (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(size) / 1024
    func shape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x * k, y: y * k, width: w * k, height: h * k), xRadius: r * k, yRadius: r * k)
    }
    let blue = [NSColor(red: 0.06, green: 0.55, blue: 0.74, alpha: 1), NSColor(red: 0.04, green: 0.2, blue: 0.42, alpha: 1)]
    NSGradient(colors: start ? [.white, NSColor(white: 0.88, alpha: 1)] : blue)!
        .draw(in: shape(100, 100, 824, 824, 185), angle: -90)
    for (x, y, a) in [(262, 527, 1.0), (527, 527, 0.85), (262, 262, 0.85), (527, 262, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
        let pane = shape(x, y, 235, 235, 36)
        if start { NSGradient(starting: NSColor(red: 0.1, green: 0.62, blue: 0.95, alpha: 1), ending: NSColor(red: 0, green: 0.4, blue: 0.82, alpha: 1))!.draw(in: pane, angle: -90) }
        else { NSColor.white.withAlphaComponent(a).setFill(); pane.fill() }
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(part).png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
