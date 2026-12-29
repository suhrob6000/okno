import AppKit

// Значок программы Windows: передаёт Okno свой адрес и сразу завершается.
if let text = Bundle.main.object(forInfoDictionaryKey: "OknoURL") as? String, let url = URL(string: text) {
    if !NSWorkspace.shared.open(url) {
        let alert = NSAlert(), russian = Bundle.preferredLocalizations(from: ["en", "ru"]).first == "ru"
        alert.messageText = russian ? "Okno не найден" : "Okno Not Found"
        alert.informativeText = russian ? "Откройте Okno один раз вручную, потом повторите." : "Open Okno once yourself, then try again."
        alert.runModal()
    }
}
