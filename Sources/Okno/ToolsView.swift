import SwiftUI
import OknoCore
import UniformTypeIdentifiers

struct ToolsView: View {
    @EnvironmentObject var box: ToolBox
    @State private var search = ""
    @State private var picking: Tool?
    @State private var panel: Tool?

    private func tools(_ group: Tool.Group) -> [Tool] {
        ToolBox.all.filter { $0.group == group && (search.isEmpty || ($0.name + $0.hint).localizedCaseInsensitiveContains(search)) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(Tool.Group.allCases, id: \.self) { group in
                    if !tools(group).isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title).font(.title3.weight(.semibold))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                                ForEach(tools(group)) { tool in ToolTile(tool: tool) { open(tool) } }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .searchable(text: $search, prompt: "Найти инструмент")
        .navigationTitle("Инструменты")
        .safeAreaInset(edge: .bottom) { status }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                      allowedContentTypes: picking.map(types) ?? [.item], allowsMultipleSelection: true) { [picking] in
            if case .success(let urls) = $0, let picking, !urls.isEmpty { box.run(picking, files: urls) }
        }
        .sheet(item: $panel) { ToolPanel(tool: $0) }
    }

    private func types(_ tool: Tool) -> [UTType] { if case .files(let t, _) = tool.kind { t } else { [.item] } }

    private func open(_ tool: Tool) {
        switch tool.kind {
        case .action: box.run(tool)
        case .files: picking = tool
        case .toggle(let key): box[keyPath: key].toggle()
        case .panel: panel = tool
        }
    }

    @ViewBuilder private var status: some View {
        if box.working != nil || box.message != nil {
            HStack(spacing: 10) {
                if let name = box.working { ProgressView().controlSize(.small); Text(name) }
                else if let text = box.message {
                    Image(systemName: box.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(box.failed ? .orange : .green)
                    Text(text).lineLimit(2)
                    if let url = box.result { Button("Показать") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                    Button("Закрыть", systemImage: "xmark") { box.message = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 14)
        }
    }
}

private struct ToolTile: View {
    @EnvironmentObject var box: ToolBox
    let tool: Tool
    let open: () -> Void
    @State private var hover = false
    @State private var dropping = false

    private var isOn: Bool { if case .toggle(let key) = tool.kind { box[keyPath: key] } else { false } }
    private var takesFiles: Bool { if case .files = tool.kind { true } else { false } }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: tool.icon).font(.title2).frame(width: 30)
                    .foregroundStyle(isOn ? Color.white : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).fontWeight(.medium).lineLimit(1)
                    Text(isOn ? String(localized: "Включено") : tool.hint).font(.caption).lineLimit(1).foregroundStyle(isOn ? Color.white.opacity(0.85) : .secondary)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isOn ? Color.white : .primary)
            .padding(12)
            .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(hover || dropping ? 0.9 : 0.45)), in: RoundedRectangle(cornerRadius: 12))
            .overlay { if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .dropDestination(for: URL.self) { urls, _ in
            guard takesFiles, !urls.isEmpty else { return false }
            box.run(tool, files: urls)
            return true
        } isTargeted: { dropping = $0 && takesFiles }
        .help(takesFiles ? String(localized: "Нажмите или перетащите сюда файлы") : tool.hint)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ToolPanel: View {
    @EnvironmentObject var box: ToolBox
    @Environment(\.dismiss) private var dismiss
    let tool: Tool

    var body: some View {
        VStack(spacing: 18) {
            Label(tool.name, systemImage: tool.icon).font(.title3.weight(.semibold))
            if case .panel(let panel) = tool.kind {
                switch panel {
                case .timer: TimerPanel()
                case .stopwatch: StopwatchPanel()
                case .countdown: CountdownPanel()
                case .units: UnitsPanel()
                case .clocks: ClocksPanel()
                case .password: PasswordPanel()
                case .qr: QRPanel()
                case .large: SearchPanel(duplicates: false)
                case .duplicates: SearchPanel(duplicates: true)
                }
            }
            HStack { Spacer(); Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 460)
    }
}

private func clock(_ t: TimeInterval) -> String {
    let s = Int(max(0, t))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
}
private let digits = Font.system(size: 52, weight: .light).monospacedDigit()

private struct TimerPanel: View {
    @EnvironmentObject var box: ToolBox
    @AppStorage("timerMinutes") private var minutes = 5
    var body: some View {
        if let end = box.timerEnd {
            TimelineView(.periodic(from: .now, by: 0.5)) { Text(clock(end.timeIntervalSince($0.date).rounded(.up))).font(digits) }
            Button("Остановить") { box.stopTimer() }
        } else {
            Text(clock(Double(minutes * 60))).font(digits)
            Stepper("Минут: \(minutes)", value: $minutes, in: 1...600).fixedSize()
            HStack { ForEach([1, 5, 10, 25, 60], id: \.self) { n in Button("\(n)") { minutes = n } } }
            Button("Запустить") { box.startTimer(Double(minutes * 60)) }.buttonStyle(.borderedProminent)
        }
    }
}

private struct StopwatchPanel: View {
    @EnvironmentObject var box: ToolBox
    var body: some View {
        TimelineView(.animation(paused: box.stopwatchStart == nil)) { c in
            let t = box.stopwatchSaved + (box.stopwatchStart.map { max(0, c.date.timeIntervalSince($0)) } ?? 0)
            Text(clock(t) + String(format: ",%02d", Int(t * 100) % 100)).font(digits)
        }
        HStack {
            Button("Сбросить") { box.stopwatchSaved = 0; if box.stopwatchStart != nil { box.stopwatchStart = Date() } }
            Button(box.stopwatchStart == nil ? "Старт" : "Стоп") {
                if let start = box.stopwatchStart { box.stopwatchSaved += Date().timeIntervalSince(start); box.stopwatchStart = nil }
                else { box.stopwatchStart = Date() }
            }.buttonStyle(.borderedProminent)
        }
    }
}

private struct CountdownPanel: View {
    @AppStorage("countdown") private var stored = Date().addingTimeInterval(86400 * 7).timeIntervalSince1970
    var body: some View {
        let date = Date(timeIntervalSince1970: stored), calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
        Text("\(abs(days))").font(digits)
        Text(days == 0 ? "Это сегодня" : days > 0 ? "дн. осталось" : "дн. прошло").foregroundStyle(.secondary)
        DatePicker("Дата", selection: Binding(get: { date }, set: { stored = $0.timeIntervalSince1970 }), displayedComponents: .date).fixedSize()
    }
}

private struct UnitsPanel: View {
    private struct Family { let name: LocalizedStringKey, units: [(LocalizedStringKey, Dimension)] }
    private let families = [
        Family(name: "Длина", units: [("мм", UnitLength.millimeters), ("см", UnitLength.centimeters), ("м", UnitLength.meters), ("км", UnitLength.kilometers), ("дюйм", UnitLength.inches), ("фут", UnitLength.feet), ("миля", UnitLength.miles)]),
        Family(name: "Вес", units: [("г", UnitMass.grams), ("кг", UnitMass.kilograms), ("т", UnitMass.metricTons), ("унция", UnitMass.ounces), ("фунт", UnitMass.pounds)]),
        Family(name: "Объём", units: [("мл", UnitVolume.milliliters), ("л", UnitVolume.liters), ("м³", UnitVolume.cubicMeters), ("чашка", UnitVolume.cups), ("галлон", UnitVolume.gallons)]),
        Family(name: "Температура", units: [("°C", UnitTemperature.celsius), ("°F", UnitTemperature.fahrenheit), ("K", UnitTemperature.kelvin)]),
        Family(name: "Данные", units: [("МБ", UnitInformationStorage.megabytes), ("ГБ", UnitInformationStorage.gigabytes), ("ТБ", UnitInformationStorage.terabytes), ("МиБ", UnitInformationStorage.mebibytes), ("ГиБ", UnitInformationStorage.gibibytes)]),
    ]
    @State private var family = 0
    @State private var from = 0
    @State private var value = 1.0
    var body: some View {
        Picker("Величина", selection: Binding(get: { family }, set: { family = $0; from = 0 })) { ForEach(families.indices, id: \.self) { Text(families[$0].name) } }.pickerStyle(.segmented).labelsHidden()
        HStack {
            TextField("Число", value: $value, format: .number).textFieldStyle(.roundedBorder)
            Picker("Из", selection: $from) { ForEach(families[family].units.indices, id: \.self) { Text(families[family].units[$0].0) } }.labelsHidden().fixedSize()
        }
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
            ForEach(families[family].units.indices.filter { $0 != from }, id: \.self) { i in
                GridRow {
                    Text(Measurement(value: value, unit: families[family].units[from].1).converted(to: families[family].units[i].1).value, format: .number.precision(.significantDigits(1...7)))
                        .monospacedDigit().textSelection(.enabled).gridColumnAlignment(.trailing)
                    Text(families[family].units[i].0).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ClocksPanel: View {
    private let cities: [(LocalizedStringKey, String)] = [("Москва", "Europe/Moscow"), ("Ташкент", "Asia/Tashkent"), ("Душанбе", "Asia/Dushanbe"), ("Дубай", "Asia/Dubai"), ("Стамбул", "Europe/Istanbul"), ("Берлин", "Europe/Berlin"), ("Лондон", "Europe/London"), ("Нью-Йорк", "America/New_York"), ("Пекин", "Asia/Shanghai"), ("Токио", "Asia/Tokyo")]
    var body: some View {
        TimelineView(.everyMinute) { c in
            Grid(alignment: .leading, horizontalSpacing: 40, verticalSpacing: 8) {
                ForEach(cities, id: \.1) { city in
                    GridRow {
                        Text(city.0)
                        Text(c.date, format: Date.FormatStyle(timeZone: TimeZone(identifier: city.1)!).weekday(.abbreviated).hour().minute()).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct PasswordPanel: View {
    @State private var length = 20.0
    @State private var symbols = true
    @State private var password = ""
    private func make() {
        let set = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789" + (symbols ? "!@#$%^&*-_=+?" : ""))
        password = String((0..<Int(length)).map { _ in set.randomElement()! })   // системный криптографический генератор
    }
    var body: some View {
        Text(password).font(.title3.monospaced()).textSelection(.enabled).multilineTextAlignment(.center)
        HStack { Text("Длина: \(Int(length))").monospacedDigit(); Slider(value: $length, in: 8...48, step: 1) }
        Toggle("Спецсимволы", isOn: $symbols)
        HStack {
            Button("Другой") { make() }
            Button("Скопировать") {
                let item = NSPasteboardItem()
                item.setString(password, forType: .string)
                item.setString("", forType: .init("org.nspasteboard.ConcealedType"))   // не попадёт в историю буфера и в Windows
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([item])
            }.buttonStyle(.borderedProminent)
        }
        .onAppear(perform: make).onChange(of: length) { make() }.onChange(of: symbols) { make() }
    }
}

private struct QRPanel: View {
    @State private var text = ""
    var body: some View {
        TextField("Ссылка или текст", text: $text).textFieldStyle(.roundedBorder)
        if !text.isEmpty, let image = ToolBox.qr(text) {
            Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().frame(width: 220, height: 220).padding(10).background(.white, in: RoundedRectangle(cornerRadius: 12))
            Button("Сохранить на рабочий стол") { ToolBox.save(image, name: "QR") }
        }
    }
}

private struct SearchPanel: View {
    let duplicates: Bool
    @State private var folder: URL?
    @State private var picking = false
    @State private var searching = false
    @State private var groups: [[ToolBox.Found]] = []

    var body: some View {
        Button(folder.map { "Папка: \($0.lastPathComponent)" } as LocalizedStringKey? ?? "Выбрать папку…") { picking = true }
            .disabled(searching)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { folder = url; search(url) } }
        if searching { ProgressView() }
        else if folder != nil {
            if groups.isEmpty { Text(duplicates ? "Одинаковых файлов нет" : "Файлов больше 50 МБ нет").foregroundStyle(.secondary) }
            else {
                List {
                    ForEach(groups, id: \.self) { group in
                        Section(duplicates ? "Копий: \(group.count)" : "") { ForEach(group) { row($0) } }
                    }
                }.frame(height: 300)
            }
        }
    }
    private func row(_ file: ToolBox.Found) -> some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().frame(width: 20, height: 20)
            Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(file.url.path)
            Spacer()
            Text(file.size, format: .byteCount(style: .file)).foregroundStyle(.secondary).monospacedDigit()
            Button("Показать", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }.labelStyle(.iconOnly).buttonStyle(.plain)
            Button("В Корзину", systemImage: "trash") {
                guard (try? FileManager.default.trashItem(at: file.url, resultingItemURL: nil)) != nil else { return }
                groups = groups.map { $0.filter { $0 != file } }.filter { $0.count > (duplicates ? 1 : 0) }
            }.labelStyle(.iconOnly).buttonStyle(.plain)
        }
    }
    private func search(_ url: URL) {
        searching = true
        Task {
            groups = await Task.detached { duplicates ? ToolBox.duplicates(in: url) : [ToolBox.large(in: url)].filter { !$0.isEmpty } }.value
            searching = false
        }
    }
}
