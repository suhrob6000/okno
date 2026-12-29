import AppKit
import AVFoundation
import CoreAudio
import CoreImage.CIFilterBuiltins
import CryptoKit
import ImageIO
import IOKit.pwr_mgt
import OknoCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Инструмент Mac: либо действие по нажатию, либо обработка файлов, либо своя панель.
struct Tool: Identifiable {
    enum Kind {
        case action(@MainActor (ToolBox) async throws -> String?)
        case files([UTType], @MainActor (ToolBox, [URL]) async throws -> String?)
        case toggle(ReferenceWritableKeyPath<ToolBox, Bool>)
        case panel(Panel)
    }
    enum Panel: String { case timer, stopwatch, countdown, units, clocks, password, qr, duplicates, large }
    enum Group: CaseIterable {
        case screen, files, time, system
        var title: LocalizedStringKey {
            switch self {
            case .screen: "Экран"
            case .files: "Файлы и медиа"
            case .time: "Время"
            case .system: "Система"
            }
        }
    }
    let name: String, icon: String, hint: String, group: Group, kind: Kind
    init(name: String.LocalizationValue, icon: String, hint: String.LocalizationValue, group: Group, kind: Kind) {
        self.name = String(localized: name); self.icon = icon; self.hint = String(localized: hint); self.group = group; self.kind = kind
    }
    var id: String { name }
}

@MainActor
final class ToolBox: ObservableObject {
    @Published var message: String?
    @Published var failed = false
    @Published var working: String?
    @Published var result: URL?
    @Published var timerEnd: Date?
    @Published var stopwatchStart: Date?
    @Published var stopwatchSaved: TimeInterval = 0
    @Published var awake = false { didSet { keepAwake() } }
    @Published var muted = false { didSet { if muted != oldValue { setMicrophone(muted: muted) } } }
    @Published var cleanDesktop = false { didSet { if cleanDesktop != oldValue { hideDesktop(cleanDesktop) } } }
    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?

    init() {
        muted = Self.microphoneMuted() ?? false
        cleanDesktop = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop").map { "\($0)" == "0" || "\($0)" == "false" } ?? false
    }

    func run(_ tool: Tool, files: [URL] = []) {
        guard working == nil else { return }
        message = nil; result = nil; failed = false
        Task {
            working = tool.name
            defer { working = nil }
            do {
                switch tool.kind {
                case .action(let work): message = try await work(self)
                case .files(_, let work): message = try await work(self, files)
                default: break
                }
            } catch { failed = true; message = error.localizedDescription }
        }
    }

    // MARK: Список

    static let all: [Tool] = [
        Tool(name: "Снимок области", icon: "viewfinder", hint: "Выделите часть экрана", group: .screen, kind: .action { try await $0.capture(["-i"]) }),
        Tool(name: "Снимок окна", icon: "macwindow", hint: "Щёлкните по окну", group: .screen, kind: .action { try await $0.capture(["-iW"]) }),
        Tool(name: "Снимок экрана", icon: "display", hint: "Весь экран целиком", group: .screen, kind: .action { try await $0.capture([]) }),
        Tool(name: "Запись экрана", icon: "record.circle", hint: "Панель записи macOS", group: .screen, kind: .action { _ in
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")); return nil }),
        Tool(name: "Текст с экрана", icon: "text.viewfinder", hint: "Распознать и скопировать", group: .screen, kind: .action { try await $0.recognize() }),
        Tool(name: "Пипетка", icon: "eyedropper", hint: "Код цвета в буфер", group: .screen, kind: .action { await $0.pickColor() }),
        Tool(name: "Чистый стол", icon: "menubar.dock.rectangle", hint: "Спрятать значки", group: .screen, kind: .toggle(\.cleanDesktop)),

        Tool(name: "Архив", icon: "archivebox", hint: "Сжать файлы в ZIP", group: .files, kind: .files([.item, .folder]) { try await $0.zip($1) }),
        Tool(name: "Распаковать", icon: "shippingbox", hint: "Открыть ZIP", group: .files, kind: .files([.zip]) { try await $0.unzip($1) }),
        Tool(name: "Уменьшить фото", icon: "arrow.down.right.and.arrow.up.left", hint: "До 1920 точек, JPEG", group: .files, kind: .files([.image]) { try await $0.convert($1, to: .jpeg, limit: 1920) }),
        Tool(name: "Фото в PNG", icon: "photo", hint: "Без потери качества", group: .files, kind: .files([.image]) { try await $0.convert($1, to: .png, limit: nil) }),
        Tool(name: "Фото в JPEG", icon: "photo.on.rectangle", hint: "Из HEIC, PNG и других", group: .files, kind: .files([.image]) { try await $0.convert($1, to: .jpeg, limit: nil) }),
        Tool(name: "Объединить PDF", icon: "doc.on.doc", hint: "Несколько в один", group: .files, kind: .files([.pdf]) { try await $0.mergePDF($1) }),
        Tool(name: "Фото в PDF", icon: "doc.richtext", hint: "Страница на каждое фото", group: .files, kind: .files([.image]) { try await $0.imagesToPDF($1) }),
        Tool(name: "Видео в GIF", icon: "film.stack", hint: "Первые 15 секунд", group: .files, kind: .files([.movie]) { try await $0.gif($1) }),
        Tool(name: "Звук из видео", icon: "waveform", hint: "Сохранить как M4A", group: .files, kind: .files([.movie]) { try await $0.audio($1) }),
        Tool(name: "QR-код", icon: "qrcode", hint: "Из текста или ссылки", group: .files, kind: .panel(.qr)),

        Tool(name: "Таймер", icon: "timer", hint: "Со звуком", group: .time, kind: .panel(.timer)),
        Tool(name: "Секундомер", icon: "stopwatch", hint: "Точность до сотых", group: .time, kind: .panel(.stopwatch)),
        Tool(name: "Дней до даты", icon: "calendar", hint: "Отпуск, дедлайн, праздник", group: .time, kind: .panel(.countdown)),
        Tool(name: "Мировое время", icon: "globe", hint: "Часы в других городах", group: .time, kind: .panel(.clocks)),

        Tool(name: "Не засыпать", icon: "cup.and.saucer", hint: "Экран не гаснет", group: .system, kind: .toggle(\.awake)),
        Tool(name: "Без микрофона", icon: "mic.slash", hint: "Во всех программах", group: .system, kind: .toggle(\.muted)),
        Tool(name: "Погасить экран", icon: "moon", hint: "Mac продолжит работать", group: .system, kind: .action { _ in
            try await background { try Shell.run("/usr/bin/pmset", ["displaysleepnow"]) }; return nil }),
        Tool(name: "Извлечь диски", icon: "eject", hint: "Все внешние сразу", group: .system, kind: .action { try await $0.eject() }),
        Tool(name: "Большие файлы", icon: "chart.bar.doc.horizontal", hint: "Что занимает место", group: .system, kind: .panel(.large)),
        Tool(name: "Дубликаты", icon: "square.on.square", hint: "Одинаковые файлы в папке", group: .system, kind: .panel(.duplicates)),
        Tool(name: "Единицы", icon: "ruler", hint: "Длина, вес, температура", group: .system, kind: .panel(.units)),
        Tool(name: "Пароль", icon: "key", hint: "Надёжный случайный", group: .system, kind: .panel(.password)),
    ]

    // MARK: Экран

    private static var pictures: URL { FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0] }

    nonisolated static func free(_ url: URL) -> URL {
        var result = url, n = 2
        while FileManager.default.fileExists(atPath: result.path) {
            result = url.deletingPathExtension().deletingLastPathComponent()
                .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(n)" + (url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"))
            n += 1
        }
        return result
    }
    private static func stamp(_ name: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return free(pictures.appendingPathComponent("\(name) \(f.string(from: Date())).png"))
    }

    static func save(_ image: CGImage, name: String) {
        let url = stamp(name)
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, image, nil)
        if CGImageDestinationFinalize(d) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func shoot(_ options: [String], to url: URL) async throws -> Bool {
        let windows = NSApp.windows.filter { $0.identifier?.rawValue == "main" && $0.isVisible }
        windows.forEach { $0.orderOut(nil) }
        defer { windows.forEach { $0.makeKeyAndOrderFront(nil) } }
        try await Task.sleep(for: .milliseconds(250))
        // Код возврата 1 — съёмку отменили клавишей Esc.
        _ = try? await background { try Shell.run("/usr/sbin/screencapture", options + [url.path]) }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func capture(_ options: [String]) async throws -> String? {
        let url = Self.stamp(String(localized: "Снимок"))
        guard try await shoot(options, to: url) else { return nil }
        if let image = NSImage(contentsOf: url) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image]) }
        result = url
        return String(localized: "Снимок на рабочем столе и в буфере обмена")
    }

    func recognize() async throws -> String? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        guard try await shoot(["-i"], to: url) else { return nil }
        let text = try await background { try Self.text(in: url) }
        guard !text.isEmpty else { return String(localized: "Текст не найден") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return String(localized: "Скопировано: \(String(text.prefix(120)))")
    }

    nonisolated static func text(in url: URL) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        try VNImageRequestHandler(url: url).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    func pickColor() async -> String? {
        guard let c = await NSColorSampler().sample()?.usingColorSpace(.sRGB) else { return nil }
        let hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        return String(localized: "\(hex) в буфере обмена")
    }

    private func hideDesktop(_ on: Bool) {
        Task {
            do {
                try await background {
                    try Shell.run("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", on ? "false" : "true"])
                    try Shell.run("/usr/bin/killall", ["Finder"])   // Finder сам запускается снова
                }
            } catch { failed = true; message = error.localizedDescription }
        }
    }

    // MARK: Файлы. Исходники не меняются: результат всегда новый файл рядом.

    func zip(_ files: [URL]) async throws -> String? {
        guard let first = files.first else { return nil }
        let name = files.count == 1 ? first.lastPathComponent : String(localized: "Архив")
        let target = Self.free(first.deletingLastPathComponent().appendingPathComponent(name + ".zip"))
        try await background {
            if files.count == 1 { try Shell.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, target.path]); return }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            for file in files { try FileManager.default.copyItem(at: file, to: Self.free(folder.appendingPathComponent(file.lastPathComponent))) }
            try Shell.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", folder.path, target.path])
        }
        return done(target)
    }

    func unzip(_ files: [URL]) async throws -> String? {
        var last: URL?
        for file in files {
            let folder = Self.free(file.deletingPathExtension())
            try await background { try Shell.run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path]) }
            last = folder
        }
        return last.map(done)
    }

    func convert(_ files: [URL], to type: UTType, limit: Int?) async throws -> String? {
        let made = try await background { try files.map { try Self.convert($0, to: type, limit: limit) } }
        return made.last.map { _ = done($0); return made.count == 1 ? String(localized: "Готово: \($0.lastPathComponent)") : String(localized: "Готово, файлов: \(made.count)") }
    }

    nonisolated static func convert(_ file: URL, to type: UTType, limit: Int?) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw OknoError("«\(file.lastPathComponent)» не картинка") }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let side = max(info?[kCGImagePropertyPixelWidth] as? Int ?? 0, info?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(limit ?? side, side)]
        let name = file.deletingPathExtension().lastPathComponent + (limit.map { " \($0)" } ?? "")
        let target = free(file.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(type.preferredFilenameExtension ?? "png"))
        guard side > 0, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let d = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else { throw OknoError("«\(file.lastPathComponent)» не удалось прочитать") }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw OknoError("Не удалось записать \(target.lastPathComponent)") }
        return target
    }

    func mergePDF(_ files: [URL]) async throws -> String? {
        guard files.count > 1 else { throw OknoError("Выберите хотя бы два PDF") }
        let target = Self.free(files[0].deletingLastPathComponent().appendingPathComponent(String(localized: "Объединённый") + ".pdf"))
        try await background { try Self.merge(files, to: target) }
        return done(target)
    }
    nonisolated static func merge(_ files: [URL], to target: URL) throws {
        let out = PDFDocument()
        for file in files {
            guard let pdf = PDFDocument(url: file), !pdf.isLocked else { throw OknoError("«\(file.lastPathComponent)» не открывается") }
            for i in 0..<pdf.pageCount { if let page = pdf.page(at: i) { out.insert(page, at: out.pageCount) } }
        }
        guard out.write(to: target) else { throw OknoError("Не удалось записать PDF") }
    }

    func imagesToPDF(_ files: [URL]) async throws -> String? {
        guard let first = files.first else { return nil }
        let out = PDFDocument()
        for file in files {
            guard let image = NSImage(contentsOf: file), let page = PDFPage(image: image) else { throw OknoError("«\(file.lastPathComponent)» не картинка") }
            out.insert(page, at: out.pageCount)
        }
        let target = Self.free(first.deletingPathExtension().appendingPathExtension("pdf"))
        guard out.write(to: target) else { throw OknoError("Не удалось записать PDF") }
        return done(target)
    }

    func gif(_ files: [URL]) async throws -> String? {
        guard let file = files.first else { return nil }
        let target = Self.free(file.deletingPathExtension().appendingPathExtension("gif"))
        try await Task.detached { try await Self.gif(file, to: target) }.value
        return done(target)
    }
    nonisolated static func gif(_ file: URL, to target: URL) async throws {
        let asset = AVURLAsset(url: file)
        let length = min(15, try await asset.load(.duration).seconds), rate = 12.0
        let count = max(1, Int(length * rate))
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 640, height: 640)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        guard let d = CGImageDestinationCreateWithURL(target as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw OknoError("Не удалось создать GIF") }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<count {
            let image = try await maker.image(at: CMTime(seconds: Double(i) / rate, preferredTimescale: 600)).image
            CGImageDestinationAddImage(d, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / rate]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(d) else { throw OknoError("Не удалось записать GIF") }
    }

    func audio(_ files: [URL]) async throws -> String? {
        guard let file = files.first else { return nil }
        let target = Self.free(file.deletingPathExtension().appendingPathExtension("m4a"))
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetAppleM4A) else { throw OknoError("В этом видео нет звука") }
        export.outputURL = target
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw export.error ?? OknoError("Не удалось извлечь звук") }
        return done(target)
    }

    @discardableResult private func done(_ url: URL) -> String { result = url; return String(localized: "Готово: \(url.lastPathComponent)") }

    static func qr(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 16, y: 16)) else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }

    // MARK: Поиск файлов

    struct Found: Identifiable, Hashable, Sendable { let url: URL, size: Int64; var id: URL { url } }

    nonisolated static func files(in folder: URL, atLeast: Int64) -> [Found] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var list: [Found] = []
        for case let url as URL in all {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let size = v.fileSize, size >= atLeast else { continue }
            list.append(Found(url: url, size: Int64(size)))
        }
        return list
    }
    nonisolated static func large(in folder: URL) -> [Found] { Array(files(in: folder, atLeast: 50 << 20).sorted { $0.size > $1.size }.prefix(100)) }

    /// Группы файлов с одинаковым содержимым.
    nonisolated static func duplicates(in folder: URL) -> [[Found]] {
        func hash(_ url: URL) -> SHA256.Digest? {
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            var sum = SHA256()
            while let data = try? file.read(upToCount: 1 << 20), !data.isEmpty { sum.update(data: data) }
            return sum.finalize()
        }
        var groups: [[Found]] = []
        for same in Dictionary(grouping: files(in: folder, atLeast: 1), by: \.size).values where same.count > 1 {
            var byHash: [Data: [Found]] = [:]
            for file in same { if let sum = hash(file.url) { byHash[Data(sum), default: []].append(file) } }
            groups += byHash.values.filter { $0.count > 1 }
        }
        func waste(_ g: [Found]) -> Int64 { g[0].size * Int64(g.count - 1) }
        return groups.sorted { waste($0) > waste($1) }
    }

    // MARK: Время

    func startTimer(_ seconds: TimeInterval) {
        timer?.invalidate()
        timerEnd = Date().addingTimeInterval(seconds)
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timerEnd = nil
                NSSound(named: "Glass")?.play()
                NSApp.requestUserAttention(.criticalRequest)
                self?.message = String(localized: "Время вышло")
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func stopTimer() { timer?.invalidate(); timerEnd = nil }

    // MARK: Система

    private func keepAwake() {
        if awake, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), String(localized: "Okno: не засыпать") as CFString, &assertion)
        } else if !awake, assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
    }

    func eject() async throws -> String? {
        let keys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let disks = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []).filter {
            guard let v = try? $0.resourceValues(forKeys: Set(keys)) else { return false }
            return v.volumeIsRootFileSystem != true && v.volumeIsLocal == true && v.volumeIsInternal != true
        }
        guard !disks.isEmpty else { return String(localized: "Внешних дисков нет") }
        for disk in disks { try await background { try NSWorkspace.shared.unmountAndEjectDevice(at: disk) } }
        return String(localized: "Извлечено дисков: \(disks.count)")
    }

    private static func microphone() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0), size = UInt32(4)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }
    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }
    static func microphoneMuted() -> Bool? {
        guard let id = microphone() else { return nil }
        var address = muteAddress, value = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }
    private func setMicrophone(muted on: Bool) {
        var address = Self.muteAddress, value = UInt32(on ? 1 : 0)
        guard let id = Self.microphone(), AudioObjectSetPropertyData(id, &address, 0, nil, 4, &value) == noErr else {
            failed = true
            message = String(localized: "Микрофон не найден или не выключается программно")
            if on { DispatchQueue.main.async { self.muted = false } }
            return
        }
    }
}

@discardableResult
func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated, operation: work).value
}
