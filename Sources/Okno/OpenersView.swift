import OknoCore
import SwiftUI

extension DocumentKind {
    var title: LocalizedStringKey {
        switch self {
        case .tables: return "Таблицы: XLS, XLSX, CSV"
        case .texts: return "Тексты: DOC, DOCX, RTF"
        case .slides: return "Презентации: PPT, PPTX"
        case .pdf: return "PDF"
        case .images: return "Картинки: PNG, JPG"
        case .links: return "Ссылки"
        }
    }
}

extension ClipboardMode {
    var title: LocalizedStringKey {
        switch self {
        case .both: return "В обе стороны"
        case .toMac: return "Только из Windows на Mac"
        case .toWindows: return "Только с Mac в Windows"
        case .off: return "Выключен"
        }
    }
}

/// Чем открывать документы и ссылки из Windows.
struct OpenersSection: View {
    @Binding var vm: VMConfig
    let session: Session?
    @State private var picking: DocumentKind?

    /// «Другая программа…» — не значение, а действие, поэтому у неё своя метка.
    private static let choose = Opener.app("")
    private func choice(_ kind: DocumentKind) -> Binding<Opener> {
        Binding(get: { vm[opener: kind] }, set: { if $0 == Self.choose { picking = kind } else { vm[opener: kind] = $0 } })
    }

    var body: some View {
        Section {
            ForEach(DocumentKind.allCases, id: \.self) { kind in
                Picker(kind.title, selection: choice(kind)) {
                    if kind != .links { Text("Mac, если в Windows нет программы").tag(Opener.auto) }
                    Text("Windows").tag(Opener.windows)
                    Text("Mac, программа по умолчанию").tag(Opener.mac)
                    if case .app(let path) = vm[opener: kind] {
                        Text(verbatim: "Mac: " + ((path as NSString).lastPathComponent as NSString).deletingPathExtension).tag(Opener.app(path))
                    }
                    Divider()
                    Text("Другая программа Mac…").tag(Self.choose)
                }
            }
            if let session { ChooseInWindows(session: session) }
        } header: { Text("Чем открывать файлы из Windows") } footer: {
            Text("Документ открывается на Mac, а после сохранения (⌘S) правки сами возвращаются в файл Windows. Если его тем временем изменили, Okno сохранит правки рядом отдельным файлом. Программы EXE и базы 1С всегда открывает Windows.").foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), allowedContentTypes: [.application]) { result in
            if let kind = picking, let url = try? result.get() { vm[opener: kind] = .app(url.path) }
            picking = nil
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
    }
}

/// Windows не даёт программам менять выбор, который человек уже сделал.
private struct ChooseInWindows: View {
    @ObservedObject var session: Session
    var body: some View {
        if !session.handlersToChoose.isEmpty {
            HStack {
                Text("Для этих типов программу надо выбрать в самой Windows: \(session.handlersToChoose.joined(separator: ", "))").foregroundStyle(.secondary)
                Spacer()
                Button("Открыть настройки Windows") { session.launch(path: "ms-settings:defaultapps"); session.show() }
            }
        }
    }
}
