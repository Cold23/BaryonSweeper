import SweeperCore
import SwiftUI

struct SweeperView: View {
    @Bindable var model: SweeperModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Group {
                    adapterSection
                    modeSection
                }
                .disabled(model.running)
                statusSection
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            logPanel
        }
        .frame(width: 540)
        .frame(minHeight: 760, idealHeight: 880, maxHeight: .infinity)
    }

    private var adapterSection: some View {
        Section {
            if model.ports.isEmpty {
                Label("No USB serial adapter found", systemImage: "cable.connector.slash")
                    .foregroundStyle(.orange)
                Text("Plug in your USB-TTL adapter. It is listed here as soon as macOS sees it. "
                     + "CP210x adapters may need the Silicon Labs driver.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Port", selection: $model.selectedPath) {
                    ForEach(model.ports) { port in
                        Text(port.title).tag(Optional(port.path))
                    }
                    if let path = model.selectedPath, !model.ports.contains(where: { $0.path == path }) {
                        Text("\((path as NSString).lastPathComponent) (disconnected)").tag(Optional(path))
                    }
                }
            }
        } header: {
            Text("USB-TTL adapter")
        } footer: {
            Text("TX connects to RX through the 1N4148 diode, stripe (cathode) toward TX, and a 10 kΩ resistor goes "
                 + "from 3V3 to RX. RX goes to the middle (K) battery contact, GND to −. Put 4.2 V on + (bench supply or "
                 + "Li-ion) and plug in the charger: both are needed. See Help → Wiring Diagram.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var modeSection: some View {
        Section {
            Picker("Battery", selection: $model.modeKind) {
                ForEach(ModeKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            if model.modeKind == .custom {
                HStack {
                    TextField("Serial", text: $model.customSerial, prompt: Text("8 hex digits"))
                        .font(.body.monospaced())
                        .frame(width: 140)
                    if let error = model.serialError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
        } header: {
            Text("Battery to emulate")
        } footer: {
            Text("Use service mode to unbrick: the PSP boots the Magic Memory Stick (DDC or JigKick).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusSection: some View {
        Section {
            let status = Status(state: model.state, mode: model.runningMode)
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if status.busy {
                        ProgressView().controlSize(.small).frame(width: 28, height: 28)
                    } else {
                        Image(systemName: status.symbol)
                            .font(.system(size: 22))
                            .foregroundStyle(status.color)
                            .frame(width: 28, height: 28)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.title).font(.headline)
                    Text(status.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)

            Button {
                model.running ? model.stop() : model.start()
            } label: {
                Text(model.running ? "Stop Service" : "Start Service")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.running ? .red : .accentColor)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.startBlocker != nil)

            if let blocker = model.startBlocker, !blocker.isEmpty {
                Text(blocker).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Outside the Form so that it takes whatever height the window has left.
    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Protocol monitor").font(.headline)
                Spacer()
                Toggle("Show packets", isOn: $model.showPackets)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Button("Copy") { model.copyLog() }
                    .controlSize(.small)
                    .disabled(model.log.isEmpty)
                Button("Clear") { model.clearLog() }
                    .controlSize(.small)
                    .disabled(model.log.isEmpty)
            }
            .padding(.horizontal, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(model.visibleLog) { line in
                            LogRow(line: line).id(line.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(maxHeight: .infinity)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: model.log.last?.id) { _, _ in
                    if let id = model.visibleLog.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .onChange(of: model.showPackets) { _, _ in
                    if let id = model.visibleLog.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }
}

private struct LogRow: View {
    let line: LogLine

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        if line.text.isEmpty {
            Divider().padding(.vertical, 4)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.time.string(from: line.date))
                    .foregroundStyle(.tertiary)
                Text(line.text)
                    .foregroundStyle(color)
                    .textSelection(.enabled)
            }
            .font(.system(.caption, design: .monospaced))
        }
    }

    private var color: Color {
        switch line.kind {
        case .info: .primary
        case .success: .green
        case .warning: .orange
        case .error: .red
        case .request, .response: .secondary
        case .noise: Color.secondary.opacity(0.6)
        }
    }
}

/// What the status row says for each service state.
struct Status {
    var title: String
    var detail: String
    var symbol = "circle"
    var color = Color.secondary
    var busy = false

    init(state: Sweeper.State?, mode: BatteryMode) {
        switch state {
        case nil, .stopped(error: nil):
            title = "Ready"
            detail = "Put the Magic Memory Stick in the PSP, take its battery out, plug in the charger and connect "
                + "4.2 V to the + contact. Then click Start Service."
            symbol = "powerplug"
        case .stopped(let error?):
            title = "Stopped"
            detail = error
            symbol = "xmark.octagon.fill"
            color = .red
        case .checkingAdapter:
            title = "Checking the adapter…"
            detail = "Sending a test line through the diode. It must come back unchanged."
            busy = true
        case .waitingForPSP:
            title = "Waiting for the PSP"
            detail = "Connect −, K and + to the PSP's battery contacts and hold them steady. The PSP turns on by "
                + "itself; do not press its power switch."
            symbol = "dot.radiowaves.left.and.right"
            color = .blue
        case .talking:
            title = "PSP is talking"
            detail = "Answering the PSP's battery requests…"
            busy = true
        case .authenticated(let key):
            title = "Battery accepted"
            let id = String(format: "0x%02X", key)
            detail = mode == .service
                ? "The PSP authenticated the battery (key \(id)) and should now boot from the Memory Stick. "
                    + "Keep the probes in place until the menu appears."
                : "The PSP authenticated the battery (key \(id))."
            symbol = "checkmark.seal.fill"
            color = .green
        case .reconnecting:
            title = "Adapter disconnected"
            detail = "Waiting for it to come back. If this keeps happening, power the PSP from the 4.2 V supply and its charger."
            symbol = "exclamationmark.triangle.fill"
            color = .orange
        }
    }
}
