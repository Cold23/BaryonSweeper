import AppKit
import Observation
import SweeperCore

enum ModeKind: String, CaseIterable, Identifiable {
    case service, autoboot, normal, custom

    var id: Self { self }

    var title: String {
        switch self {
        case .service: "Service mode: boots from the Memory Stick (serial FFFFFFFF)"
        case .autoboot: "Autoboot (serial 00000000)"
        case .normal: "Normal battery"
        case .custom: "Custom serial"
        }
    }
}

struct LogLine: Identifiable {
    let id: Int
    let date: Date
    let kind: Sweeper.LogKind
    let text: String

    var isPacket: Bool { [.request, .response, .noise].contains(kind) }
}

@MainActor
@Observable
final class SweeperModel {
    private let defaults = UserDefaults.standard

    var ports: [SerialPortInfo] = []
    var selectedPath: String? { didSet { defaults.set(selectedPath, forKey: "port") } }
    var modeKind: ModeKind { didSet { defaults.set(modeKind.rawValue, forKey: "mode") } }
    var customSerial: String { didSet { defaults.set(customSerial, forKey: "customSerial") } }
    var showPackets: Bool { didSet { defaults.set(showPackets, forKey: "showPackets") } }

    /// nil until the service has run once.
    private(set) var state: Sweeper.State?
    private(set) var runningMode: BatteryMode = .service
    private(set) var log: [LogLine] = []
    private var nextLogID = 0
    private var sweeper: Sweeper?
    @ObservationIgnored private var watcher: SerialPortWatcher?
    /// Development: scripts/simulate-psp.py runs the app against a fake PSP on a pseudo-terminal.
    @ObservationIgnored private let simulatedPort = ProcessInfo.processInfo.environment["SWEEPER_SIMULATED_PORT"]

    init() {
        selectedPath = defaults.string(forKey: "port")
        modeKind = defaults.string(forKey: "mode").flatMap(ModeKind.init) ?? .service
        customSerial = defaults.string(forKey: "customSerial") ?? ""
        showPackets = defaults.object(forKey: "showPackets") as? Bool ?? true
        refreshPorts()
        watcher = SerialPortWatcher { [weak self] in self?.refreshPorts() }
        if let simulatedPort {
            selectedPath = simulatedPort
            start()
        }
    }

    var running: Bool { sweeper != nil }

    var mode: BatteryMode {
        switch modeKind {
        case .service: .service
        case .autoboot: .autoboot
        case .normal: .normal
        case .custom: .custom(customSerial)
        }
    }

    var serialError: String? {
        do {
            _ = try mode.serialBytes()
            return nil
        } catch {
            return "\(error)"
        }
    }

    var startBlocker: String? {
        if running { return nil }
        if selectedPath == nil { return ports.isEmpty ? "" : "Choose the adapter's port." }
        return serialError
    }

    var visibleLog: [LogLine] { showPackets ? log : log.filter { !$0.isPacket } }

    func refreshPorts() {
        ports = SerialPorts.usbAdapters()
        if let simulatedPort { ports.append(SerialPortInfo(path: simulatedPort, usbProduct: "Simulated PSP")) }
        // While running, keep the port even if it vanishes: the service waits for it to come back.
        if !running, !ports.contains(where: { $0.path == selectedPath }) {
            selectedPath = ports.first?.path
        }
    }

    func start() {
        guard !running, let path = selectedPath, let serial = try? mode.serialBytes() else { return }
        runningMode = mode
        if !log.isEmpty { append(.info, "") }
        append(.info, "Starting on \(path).")
        let sweeper = Sweeper(path: path, serial: serial) { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(event) }
            }
        }
        self.sweeper = sweeper
        sweeper.start()
    }

    func stop() {
        sweeper?.stop()
    }

    private func apply(_ event: Sweeper.Event) {
        switch event {
        case .state(let new):
            state = new
            if case .stopped = new {
                sweeper = nil
                refreshPorts()
            }
        case .log(let kind, let text):
            append(kind, text)
        }
    }

    private func append(_ kind: Sweeper.LogKind, _ text: String) {
        log.append(LogLine(id: nextLogID, date: Date(), kind: kind, text: text))
        nextLogID += 1
        if log.count > 20_000 { log.removeFirst(log.count - 20_000) }
    }

    func clearLog() {
        log.removeAll()
    }

    func copyLog() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let text = log.map { $0.text.isEmpty ? "" : "\(formatter.string(from: $0.date))  \($0.text)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
