import AppKit
import OknoCore

/// Документы Windows, открытые программами Mac. Сохранённое на Mac возвращается в файл Windows.
/// Где лежит этот файл, знает только агент: отсюда уходит лишь номер, который он сам выдал.
@MainActor
final class DocumentBridge {
    private struct Document {
        let id: String
        var watch: SaveWatch
        var sum: String?            // что сейчас лежит в Windows
        var sending: (version: SavedVersion?, since: Date)?
    }
    private var documents: [Document] = []
    private let exchange: URL?
    private let ask: ([String: Any]) -> Bool
    private let tell: (String) -> Void
    /// Программы и скрипты из Windows на Mac не запускаем.
    static let types = Set(DocumentKind.allCases.filter { $0 != .links }.flatMap(\.types) + ["txt"])

    /// ask возвращает false, когда агент не подключён.
    init(exchange: URL?, ask: @escaping ([String: Any]) -> Bool, tell: @escaping (String) -> Void) {
        self.exchange = exchange; self.ask = ask; self.tell = tell
    }

    /// Переносит файл из папки обмена в рабочую копию. id — номер документа у агента;
    /// nil, если агент старый: тогда копия только для чтения, чтобы правки не потерялись незаметно.
    func adopt(_ file: URL, id: String?, in root: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let folder = try (root ?? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("local.okno.app/Из Windows")).appendingPathComponent("\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(file.lastPathComponent)
        try fm.moveItem(at: file, to: copy)
        rmdir(file.deletingLastPathComponent().path)   // удалится, только если папка обмена опустела
        try fm.setAttributes([.posixPermissions: id == nil ? 0o444 : 0o600], ofItemAtPath: copy.path)
        if let id { documents.append(Document(id: id, watch: SaveWatch(copy))) }
        return copy
    }

    func open(_ file: URL, id: String?, with opener: Opener) {
        guard Self.types.contains(file.pathExtension.lowercased()) else {
            tell(String(localized: "«\(file.lastPathComponent)» не открыт: Okno открывает на Mac только документы."))
            return
        }
        do {
            let copy = try adopt(file, id: id)
            Self.show(copy, with: opener) { [tell] in tell(String(localized: "На Mac нет программы для «\(copy.lastPathComponent)».")) }
        } catch { tell(error.localizedDescription) }
    }
    static func show(_ url: URL, with opener: Opener, failed: @escaping @MainActor () -> Void) {
        if case .app(let path) = opener, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: path), configuration: .init()) { _, error in
                if error != nil { Task { @MainActor in if !NSWorkspace.shared.open(url) { failed() } } }
            }
        } else if !NSWorkspace.shared.open(url) { failed() }
    }

    /// Вызывается раз в секунду. Возвращает true, если что-то сохранили: Windows пора разбудить.
    @discardableResult func poll() -> Bool {
        guard let exchange else { return false }
        var saved = false
        for i in documents.indices {
            // Ответа нет минуту: Windows перезагрузилась или спит. Отправим ещё раз.
            if let sending = documents[i].sending {
                guard Date().timeIntervalSince(sending.since) > 60 else { continue }
                sending.version?.remove()
                documents[i].sending = nil
            }
            guard documents[i].watch.poll() else { continue }
            saved = true
            let id = documents[i].id, file = documents[i].watch.file
            documents[i].sending = (nil, Date())
            Task {
                do { sent(id, try await Task.detached { try SavedVersion(file, exchange: exchange) }.value) }
                catch { failed(id, error.localizedDescription) }
            }
        }
        return saved
    }
    private func sent(_ id: String, _ version: SavedVersion) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { version.remove(); return }
        // Программа только пересохранила то же самое.
        if version.sum == documents[i].sum { version.remove(); documents[i].sending = nil; documents[i].watch.accept(); return }
        if ask(["t": "docback", "id": id, "drop": version.drop, "sum": version.sum]) { documents[i].sending = (version, Date()) }
        else { version.remove(); documents[i].sending = nil }   // агента нет: попробуем в следующий раз
    }
    private func failed(_ id: String, _ why: String) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].sending?.version?.remove()
        documents[i].sending = nil
        documents[i].watch.accept()   // не повторяем каждую секунду, ждём следующего сохранения
        let file = documents[i].watch.file
        tell(String(localized: "Правки «\(file.lastPathComponent)» не вернулись в Windows: \(why)\nФайл с правками на Mac: \(file.path)"))
    }

    /// Ответ агента.
    func handle(_ m: [String: Any]) {
        guard let id = m["id"] as? String, let i = documents.firstIndex(where: { $0.id == id }),
              let version = documents[i].sending?.version, version.drop == m["drop"] as? String else { return }
        let text = m["text"] as? String ?? ""
        guard let state = m["state"] as? String, state != "error" else { failed(id, text); return }
        version.remove()
        documents[i].sending = nil
        documents[i].sum = version.sum
        documents[i].watch.accept()
        guard state == "copy" else { return }
        let name = documents[i].watch.file.lastPathComponent
        let why: String
        switch m["reason"] as? String {
        case "changed": why = String(localized: "«\(name)» тем временем изменили в Windows.")
        case "busy": why = String(localized: "«\(name)» занят программой Windows.")
        case "missing": why = String(localized: "«\(name)» в Windows уже удалён.")
        default: why = String(localized: "«\(name)» в Windows защищён от записи.")
        }
        tell(why + " " + String(localized: "Правки с Mac сохранены отдельно: \(text)"))
    }

    /// Связь прервалась: неподтверждённое отправим снова.
    func disconnected() {
        for i in documents.indices { documents[i].sending?.version?.remove(); documents[i].sending = nil }
    }
    /// Windows выключена, возвращать некуда. Копии закрываем от записи: программа Mac предложит «Сохранить как».
    func end() {
        for document in documents {
            let file = document.watch.file
            if document.watch.hasChanges || document.sending != nil {
                tell(String(localized: "Правки «\(file.lastPathComponent)» не успели вернуться в Windows. Файл с правками на Mac: \(file.path)"))
            }
            document.sending?.version?.remove()
            try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: file.deletingLastPathComponent().path)
        }
        documents = []
    }
}

extension NSPasteboard {
    /// Текст из Windows вместе с оформлением, если оно есть.
    func put(text: String, html: Data?, rtf: Data?) {
        clearContents()
        setString(text.replacingOccurrences(of: "\r\n", with: "\n"), forType: .string)
        if let page = html.flatMap(ClipboardHTML.page(fromWindows:)) { setData(page, forType: .html) }
        if let rtf, rtf.starts(with: Data("{\\rtf".utf8)), rtf.count <= ClipboardHTML.limit { setData(Data(rtf.prefix { $0 != 0 }), forType: .rtf) }
    }
    /// Оформление текста для Windows.
    var rich: [String: String] {
        var result: [String: String] = [:]
        if let data = data(forType: .html), data.count <= ClipboardHTML.limit, let html = string(forType: .html),
           let windows = ClipboardHTML.windows(fromPage: html) { result["html"] = windows.base64EncodedString() }
        if let rtf = data(forType: .rtf), rtf.count <= ClipboardHTML.limit { result["rtf"] = rtf.base64EncodedString() }
        return result
    }
}
