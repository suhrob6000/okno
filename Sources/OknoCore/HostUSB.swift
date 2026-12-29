import DiskArbitration
import Foundation
import IOKit

/// USB-устройство, подключённое к Mac.
public struct USBDevice: Identifiable, Hashable, Sendable {
    public let name: String, vendor: Int, product: Int, location: Int
    public var id: String { "host-\(String(location, radix: 16))-\(String(vendor, radix: 16))-\(String(product, radix: 16))" }

    /// Только те, что имеет смысл отдавать Windows. Концентраторы, клавиатуры, мыши и флешки macOS держит сама:
    /// сканер-клавиатура и так печатает в окно Windows, а флешка видна как папка.
    public static func available() -> [USBDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [USBDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() }
            guard let vendor = value("idVendor") as? Int, let product = value("idProduct") as? Int else { continue }
            if (value("bDeviceClass") as? Int) == 9 || !Set(interfaces(service)).isDisjoint(with: [3, 8, 9]) { continue }
            let name = (value("USB Product Name") ?? value("kUSBProductString")) as? String ?? String(format: "USB %04x:%04x", vendor, product)
            result.append(USBDevice(name: name, vendor: vendor, product: product, location: value("locationID") as? Int ?? 0))
        }
        return result.sorted { $0.name < $1.name }
    }

    private static func interfaces(_ service: io_service_t) -> [Int] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [Int] = []
        while case let child = IOIteratorNext(iterator), child != 0 {
            if let n = IORegistryEntryCreateCFProperty(child, "bInterfaceClass" as CFString, nil, 0)?.takeRetainedValue() as? Int { result.append(n) }
            IOObjectRelease(child)
        }
        return result
    }

    public func attach(socket: String) throws {
        try QMP.execute("device_add", ["driver": "usb-host", "id": id, "bus": "usb.0", "vendorid": vendor, "productid": product], socket: socket)
        // QEMU сообщает об успехе, даже если macOS устройство не отдала: проверяем по списку подключённых.
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.5)
            if try Self.attached(socket: socket).contains(id) { return }
        }
        try? detach(socket: socket)
        throw OknoError("macOS не отдала «\(name)»: им занята другая программа или системный драйвер.")
    }
    public func detach(socket: String) throws { try QMP.execute("device_del", ["id": id], socket: socket) }
    static func attached(socket: String) throws -> Set<String> {
        let text = try QMP.execute("human-monitor-command", ["command-line": "info usb"], socket: socket) as? String ?? ""
        return Set(text.split(separator: "\n").compactMap { line in line.range(of: "ID: ").map { r in line[r.upperBound...].trimmingCharacters(in: .whitespaces) } })
    }
}

public enum USBVolumes {
    /// Флешки и внешние диски USB. Образы .dmg и сетевые диски сюда не входят.
    public static func mounted() -> [URL] {
        guard let session = DASessionCreate(nil) else { return [] }
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []).filter { url in
            guard url.path.hasPrefix("/Volumes/"), let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
                  let info = DADiskCopyDescription(disk) as? [String: Any] else { return false }
            return info[kDADiskDescriptionDeviceProtocolKey as String] as? String == "USB"
        }
    }
}
