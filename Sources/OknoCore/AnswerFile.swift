import CryptoKit
import Foundation

/// Файл ответов: выбор языка, лицензии, редакции и диска остаётся за пользователем.
/// Он лишь отключает проверки Secure Boot/TPM, которых в прошивке QEMU нет, и ставит сетевой драйвер.
public enum AnswerFile {
    public static func xml(hasDrivers: Bool, account: String? = nil, password: String? = nil, edition: WindowsEdition? = nil) -> String {
        let checks = ["BypassTPMCheck", "BypassSecureBootCheck"].enumerated().map { i, key in
            command(i + 1, "reg add HKLM\\SYSTEM\\Setup\\LabConfig /v \(key) /t REG_DWORD /d 1 /f")
        }.joined()
        // Без сетевого драйвера первичная настройка Windows иначе не даст продолжить.
        let specialize = hasDrivers
            ? "cmd /c for %d in (D E F G H I J) do if exist %d:\\NetKVM\\w11\\ARM64 pnputil /add-driver %d:\\NetKVM\\w11\\ARM64\\*.inf /install"
            : "reg add HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\OOBE /v BypassNRO /t REG_DWORD /d 1 /f"
        // Местная учётная запись, с паролем или без: штатная возможность файла ответов Windows.
        let name = (account ?? "").trimmingCharacters(in: .whitespaces)
        // Проход oobeSystem есть только с местной учётной записью: первая настройка с аккаунтом Microsoft должна идти обычным порядком.
        let user = name.isEmpty || !VMConfig.validAccount(name) ? "" : """
          <settings pass="oobeSystem">
            <component name="Microsoft-Windows-Shell-Setup" \(attributes)>
              <OOBE><HideOnlineAccountScreens>true</HideOnlineAccountScreens><ProtectYourPC>3</ProtectYourPC></OOBE>
              <UserAccounts><LocalAccounts><LocalAccount wcm:action="add"><Password><Value>\(escape(password ?? ""))</Value><PlainText>true</PlainText></Password><Group>Administrators</Group><Name>\(escape(name))</Name></LocalAccount></LocalAccounts></UserAccounts>
            </component>
          </settings>
        """
        // Выбранная редакция: её имя одинаковое в образах на всех языках.
        let image = edition.map { "<ImageInstall><OSImage><InstallFrom><MetaData wcm:action=\"add\"><Key>/IMAGE/NAME</Key><Value>\($0.image)</Value></MetaData></InstallFrom></OSImage></ImageInstall>" } ?? ""
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
          <settings pass="windowsPE">
            <component name="Microsoft-Windows-Setup" \(attributes)>
              \(image)<UserData>
                <ProductKey><Key>00000-00000-00000-00000-00000</Key><WillShowUI>Always</WillShowUI></ProductKey>
                <AcceptEula>false</AcceptEula>
              </UserData>
              <RunSynchronous>\(checks)</RunSynchronous>
            </component>
          </settings>
          <settings pass="specialize">
            <component name="Microsoft-Windows-Deployment" \(attributes)>
              <RunSynchronous>\(command(1, specialize))\(command(2, firstLogon))\(user.isEmpty ? "" : command(3, noPrivacyScreen))</RunSynchronous>
            </component>
          </settings>
        \(user)
        </unattend>
        """
    }

    private static let attributes = #"processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS""#

    /// Драйверы и агент ставятся при первом входе.
    private static let firstLogon = "reg add HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce /v Okno /d \"cmd /c for %d in (D E F G H I J) do if exist %d:\\okno\\install.ps1 powershell -ExecutionPolicy Bypass -File %d:\\okno\\install.ps1\" /f"

    /// Экран «Параметры конфиденциальности» иначе показывается дважды. install.ps1 выбирает за человека самое закрытое и политику снимает.
    private static let noPrivacyScreen = "reg add HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\OOBE /v DisablePrivacyExperience /t REG_DWORD /d 1 /f"

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }

    private static func command(_ order: Int, _ path: String) -> String {
        "<RunSynchronousCommand wcm:action=\"add\"><Order>\(order)</Order><Path>\(path)</Path></RunSynchronousCommand>"
    }

    /// Внутри .app файлы лежат в Resources/Guest, при запуске из исходников берутся рядом с кодом.
    static var guestFolder: URL? {
        var places = [Bundle.main.resourceURL?.appendingPathComponent("Guest")].compactMap { $0 }
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Guest"))
        #endif
        return places
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("OknoAgent.cs").path) }
    }

    /// Пересобирает диск с агентом, если он изменился: Windows увидит новую версию и обновит агент.
    public static func refresh(for vm: VMConfig, paths: VMPaths, gpu: URL? = nil, graphics: URL? = nil) throws {
        // «+»: драйверы на самом диске OKNO, раньше их брали с отдельного образа.
        let stamp = try !vm.isWindows ? LinuxTools.version() + LinuxTools.list(vm.shares)
            : version(gpu, graphics) + " \(hasDrivers(vm)) \(vm.token) \(AgentServer.defaultPort)" + (vm.account.map { " " + $0 } ?? "") + (vm.installing && drivers != nil ? "+" : "")
                + (vm.installing ? (vm.edition.map { " " + $0.rawValue } ?? "") + (SetupPassword.exists(paths) ? " key" : "") : "")
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.answerISO.path),
           (try? String(contentsOf: paths.answerVersion, encoding: .utf8)) == stamp { return }
        let new = paths.folder.appendingPathComponent("answer-new.iso")
        try? fm.removeItem(at: new)
        if vm.isWindows {
            // Пароль есть только на диске для установки. После неё диск пересобирается без него.
            if !vm.installing { SetupPassword.remove(paths) }
            try buildISO(at: new, hasDrivers: hasDrivers(vm), token: vm.token, gpu: gpu, graphics: graphics, account: vm.installing ? vm.account : nil,
                         password: SetupPassword.read(paths), edition: vm.installing ? vm.edition : nil, drivers: vm.installing ? drivers : nil)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: new.path)
        }
        else { try LinuxTools.build(at: new, folders: vm.shares) }
        try? fm.removeItem(at: paths.answerISO)
        try fm.moveItem(at: new, to: paths.answerISO)
        try stamp.write(to: paths.answerVersion, atomically: true, encoding: .utf8)
    }

    /// Версия агента на диске, который подключён к этой машине: в неё входят и драйверы, а они зависят от настроек машины.
    public static func version(on paths: VMPaths) -> String {
        (try? String(contentsOf: paths.answerVersion, encoding: .utf8)).flatMap { $0.split(separator: " ").first.map(String.init) } ?? ""
    }

    /// Подписанные драйверы virtio-win, которые нужны Okno.
    static var drivers: URL? {
        guard let url = guestFolder?.deletingLastPathComponent().appendingPathComponent("drivers"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("NetKVM/w11/ARM64/netkvm.inf").path) else { return nil }
        return url
    }
    static func hasDrivers(_ vm: VMConfig) -> Bool { vm.driversISO != nil || drivers != nil }

    public static func version(_ gpu: URL? = nil, _ graphics: URL? = nil) throws -> String {
        guard let guest = guestFolder else { throw OknoError("В приложении нет файлов агента Windows") }
        var hash = SHA256()
        for name in guestFiles { hash.update(data: try Data(contentsOf: guest.appendingPathComponent(name))) }
        if let gpu { hash.update(data: try Data(contentsOf: gpu.appendingPathComponent("viogpu3d.inf"))) }
        if let graphics {
            for name in try FileManager.default.contentsOfDirectory(atPath: graphics.path).sorted() where name.hasSuffix(".dll") {
                hash.update(data: try Data(contentsOf: graphics.appendingPathComponent(name), options: .mappedIfSafe))
            }
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    private static let guestFiles = ["OknoAgent.cs", "Seamless.cs", "Json.cs", "install.ps1", "printer.ps1"]

    public static func buildISO(at url: URL, hasDrivers: Bool, token: String, gpu: URL? = nil, graphics: URL? = nil, account: String? = nil, password: String? = nil, edition: WindowsEdition? = nil, drivers: URL? = nil) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try xml(hasDrivers: hasDrivers, account: account, password: password, edition: edition)
            .write(to: dir.appendingPathComponent("autounattend.xml"), atomically: true, encoding: .utf8)
        let tools = dir.appendingPathComponent("okno")
        try fm.createDirectory(at: tools, withIntermediateDirectories: true)
        guard let guest = guestFolder else { throw OknoError("В приложении нет файлов агента Windows") }
        for name in guestFiles {
            // BOM нужен, чтобы PowerShell 5 прочитал кириллицу как UTF-8.
            let body = try Data(contentsOf: guest.appendingPathComponent(name))
            try (Data([0xef, 0xbb, 0xbf]) + body).write(to: tools.appendingPathComponent(name))
        }
        // Те же папки, что на диске virtio-win: их ищут файл ответов и install.ps1.
        if let drivers { for item in try fm.contentsOfDirectory(at: drivers, includingPropertiesForKeys: nil) where !item.lastPathComponent.hasPrefix(".") { try fm.copyItem(at: item, to: dir.appendingPathComponent(item.lastPathComponent)) } }
        if let gpu { try fm.copyItem(at: gpu, to: tools.appendingPathComponent("gpu3d")) }
        if let graphics { try fm.copyItem(at: graphics, to: tools.appendingPathComponent("graphics")) }
        try JSONSerialization.data(withJSONObject: ["token": token, "port": Int(AgentServer.defaultPort), "zone": TimeZone.current.identifier], options: .sortedKeys)
            .write(to: tools.appendingPathComponent("config.json"))
        try version(gpu, graphics).write(to: tools.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
        try Shell.run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "OKNO", "-o", url.path, dir.path])
    }
}

public enum ISOCheck {
    /// true, если образ содержит загрузчик для ARM64.
    public static func isARM64(_ path: String) throws -> Bool {
        let fm = FileManager.default
        // Гибридные образы Linux hdiutil может не примонтировать, поэтому сначала читаем список файлов.
        if let list = try? Shell.run("/usr/bin/bsdtar", ["-tf", path]), String(decoding: list, as: UTF8.self).lowercased().contains("efi/boot/bootaa64.efi") { return true }
        let mount = fm.temporaryDirectory.appendingPathComponent("okno-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }
        try Shell.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noverify", "-mountpoint", mount.path, path])
        defer { _ = try? Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
        return fm.fileExists(atPath: mount.appendingPathComponent("efi/boot/bootaa64.efi").path)
    }
}
