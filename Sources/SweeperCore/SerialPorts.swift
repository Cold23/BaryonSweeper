import Foundation
import IOKit
import IOKit.serial

public struct SerialPortInfo: Identifiable, Hashable, Sendable {
    public var id: String { path }
    /// The callout device, for example /dev/cu.usbserial-1410.
    public let path: String
    public let usbProduct: String?
    public let usbVendorID: Int?

    public init(path: String, usbProduct: String? = nil, usbVendorID: Int? = nil) {
        self.path = path
        self.usbProduct = usbProduct
        self.usbVendorID = usbVendorID
    }

    public var isUSB: Bool { usbVendorID != nil }

    /// The USB-to-serial chip, recognised from the USB vendor ID.
    public var chip: String? {
        switch usbVendorID {
        case 0x0403: "FTDI"
        case 0x10C4: "CP210x"
        case 0x1A86: "CH340"
        case 0x067B: "PL2303"
        default: nil
        }
    }

    public var title: String {
        let name = (path as NSString).lastPathComponent
        let label = chip ?? usbProduct?.trimmingCharacters(in: .whitespaces)
        return label.map { "\($0) – \(name)" } ?? name
    }
}

public enum SerialPorts {
    /// USB serial adapters. Built-in ports such as Bluetooth-Incoming-Port are left out.
    public static func usbAdapters() -> [SerialPortInfo] {
        all().filter(\.isUSB)
    }

    static func all() -> [SerialPortInfo] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching(), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var ports: [SerialPortInfo] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let path = property(service, kIOCalloutDeviceKey) as? String else { continue }
            let vendor = searchParents(service, "idVendor") as? Int
            ports.append(SerialPortInfo(path: path, usbProduct: searchParents(service, "USB Product Name") as? String,
                                        usbVendorID: vendor))
        }
        return ports.sorted { $0.path < $1.path }
    }

    static func matching() -> CFMutableDictionary {
        let dictionary = IOServiceMatching(kIOSerialBSDServiceValue)! as NSMutableDictionary
        dictionary[kIOSerialBSDTypeKey] = kIOSerialBSDAllTypes
        return dictionary as CFMutableDictionary
    }

    private static func property(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func searchParents(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }
}

/// Calls `onChange` on the main thread when a serial port appears or disappears.
public final class SerialPortWatcher {
    private let notifyPort: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?

    public init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        notifyPort = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(notifyPort, .main)

        let callback: IOServiceMatchingCallback = { refcon, iterator in
            SerialPortWatcher.drain(iterator)
            Unmanaged<SerialPortWatcher>.fromOpaque(refcon!).takeUnretainedValue().scheduleChange()
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            if IOServiceAddMatchingNotification(notifyPort, type, SerialPorts.matching(), callback, refcon, &iterator) == KERN_SUCCESS {
                Self.drain(iterator)
                iterators.append(iterator)
            }
        }
    }

    deinit {
        pending?.cancel()
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(notifyPort)
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    /// The /dev node can lag the IOKit notification a little, so wait before reporting.
    private func scheduleChange() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
