import Foundation

/// Куда передаётся общий буфер обмена.
public enum ClipboardMode: String, Codable, CaseIterable, Sendable {
    case both, toMac, toWindows, off
    public var fromGuest: Bool { self == .both || self == .toMac }
    public var fromMac: Bool { self == .both || self == .toWindows }
}

public enum ClipboardState: Equatable, Sendable {
    case off, waiting, ready
    /// Другая программа долго держала буфер, последнее копирование не передано.
    case busy
}

/// «HTML Format» буфера Windows: заголовок со смещениями в байтах и страница в UTF-8.
/// Так Excel, Word и браузеры передают таблицы с оформлением.
public enum ClipboardHTML {
    /// Больше этого в обе стороны передаём только текст.
    public static let limit = 4 << 20
    private static let start = "<!--StartFragment-->", end = "<!--EndFragment-->"

    /// Страница для Mac из данных Windows; nil, если это не «HTML Format».
    public static func page(fromWindows raw: Data) -> Data? {
        let bytes = Data(raw.prefix { $0 != 0 })
        guard bytes.count <= limit else { return nil }
        var fields: [String: Int] = [:]
        for line in String(decoding: bytes.prefix(512), as: UTF8.self).split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, !line.hasPrefix("<") else { break }
            fields[String(pair[0]), default: -1] = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? -1
        }
        func part(_ a: String, _ b: String) -> Data? {
            guard let from = fields[a], let to = fields[b], from >= 0, to > from, to <= bytes.count else { return nil }
            return bytes.subdata(in: from..<to)
        }
        // StartHTML = -1 означает, что есть только сам фрагмент.
        guard let html = part("StartHTML", "EndHTML") ?? part("StartFragment", "EndFragment"),
              html.contains(UInt8(ascii: "<")) else { return nil }
        // Без метки программы Mac читают страницу не в UTF-8.
        return Data("<meta charset=\"utf-8\">".utf8) + html
    }

    /// Данные для Windows из HTML на Mac.
    public static func windows(fromPage page: String) -> Data? {
        var html = page
        if !html.contains(start) || !html.contains(end) {
            let body = html.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive])
            let close = html.range(of: "</body>", options: [.caseInsensitive, .backwards])
            if let body, let close, body.upperBound <= close.lowerBound {
                html.insert(contentsOf: end, at: close.lowerBound)
                html.insert(contentsOf: start, at: body.upperBound)
            } else { html = "<html><body>\(start)\(html)\(end)</body></html>" }
        }
        let data = Data(html.utf8)
        guard data.count <= limit, let from = data.range(of: Data(start.utf8)),
              let to = data.range(of: Data(end.utf8), options: .backwards), from.upperBound <= to.lowerBound else { return nil }
        func head(_ size: Int) -> String {
            "Version:0.9\r\n" + [("StartHTML", size), ("EndHTML", size + data.count),
                                 ("StartFragment", size + from.upperBound), ("EndFragment", size + to.lowerBound)]
                .map { "\($0.0):" + String(format: "%010d", $0.1) + "\r\n" }.joined()
        }
        return Data(head(head(0).utf8.count).utf8) + data
    }
}
