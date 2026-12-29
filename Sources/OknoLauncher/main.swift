import AppKit

// Значок программы Windows: передаёт Okno свой адрес и сразу завершается.
if let text = Bundle.main.object(forInfoDictionaryKey: "OknoURL") as? String, let url = URL(string: text) {
    if !NSWorkspace.shared.open(url) {
        let alert = NSAlert()
        alert.messageText = "Okno не найден"
        alert.informativeText = "Откройте Okno один раз вручную, потом повторите."
        alert.runModal()
    }
}
