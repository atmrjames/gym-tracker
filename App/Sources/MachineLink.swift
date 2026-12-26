import CoreBluetooth
import SwiftUI
import GymCore
import GymStore

/// A treadmill, bike, rower or cross trainer over Bluetooth FTMS (James, 15 Dec: connected gym equipment).
/// Connect from the workout's ⋯ menu; while connected its live numbers show under the top bar, and a logged
/// timed set takes the distance covered since the set's timer started.
@MainActor @Observable final class MachineLink: NSObject {
    static let shared = MachineLink()

    struct Found: Identifiable { var id: UUID; var name: String; var rssi: Int }

    private(set) var found: [Found] = []
    private(set) var scanning = false
    private(set) var connectedName: String?
    private(set) var reading: MachineReading?
    private(set) var problem: String?
    /// Distance on the machine when the current set began, for that set's distance.
    @ObservationIgnored private var markDistance: Double?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var connected: CBPeripheral?
    @ObservationIgnored private var wantScan = false

    var isConnected: Bool { connectedName != nil }

    func scan() {
        problem = nil
        wantScan = true
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        else if central?.state == .poweredOn { startScan() }
    }

    private func startScan() {
        found = []
        scanning = true
        central?.scanForPeripherals(withServices: [CBUUID(string: FitnessMachine.service)])
        Task { try? await Task.sleep(for: .seconds(20)); stopScan() }
    }

    func stopScan() { central?.stopScan(); scanning = false; wantScan = false }

    func connect(_ id: UUID) {
        guard let p = peripherals[id] else { return }
        stopScan()
        disconnect()
        connected = p
        p.delegate = self
        central?.connect(p)
    }

    func disconnect() {
        if let connected { central?.cancelPeripheralConnection(connected) }
        connected = nil; connectedName = nil; reading = nil; markDistance = nil
    }

    /// A set's timer started (or the previous set was logged): distance counts from here.
    func mark() { markDistance = reading?.distanceM }

    /// Metres since the mark, if the machine sends distance.
    func distanceSinceMark() -> Double? {
        guard let now = reading?.distanceM else { return nil }
        let d = now - (markDistance ?? now)
        return d > 0 ? d : nil
    }

    fileprivate func discovered(_ p: CBPeripheral, rssi: Int) {
        peripherals[p.identifier] = p
        let name = p.name ?? "Fitness machine"
        if let i = found.firstIndex(where: { $0.id == p.identifier }) { found[i].rssi = rssi }
        else { found.append(Found(id: p.identifier, name: name, rssi: rssi)) }
        found.sort { $0.rssi > $1.rssi }   // nearest first
    }

    fileprivate func didConnect(_ p: CBPeripheral) {
        connectedName = p.name ?? "Fitness machine"
        p.discoverServices([CBUUID(string: FitnessMachine.service)])
    }

    fileprivate func received(_ bytes: [UInt8], kind: MachineReading.Kind) {
        let new = FitnessMachine.parse(bytes, kind: kind)
        reading = FitnessMachine.merge(reading, new)
        if markDistance == nil { markDistance = reading?.distanceM }
        if let reading { Countdown.shared.machine(reading) }
    }

    fileprivate func lost(_ id: UUID) {
        guard id == connected?.identifier else { return }   // the last machine letting go after switching to another
        if connected != nil { problem = "Lost the connection to \(connectedName ?? "the machine")." }
        connected = nil; connectedName = nil
    }

    fileprivate func stateChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn: if wantScan { startScan() }
        case .unauthorized: problem = "Bluetooth is off for Gym in Settings › Privacy › Bluetooth."
        case .poweredOff: problem = "Bluetooth is off."
        default: break
        }
    }
}

extension MachineLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        Task { @MainActor in self.stateChanged(s) }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let r = RSSI.intValue
        nonisolated(unsafe) let p = peripheral
        Task { @MainActor in self.discovered(p, rssi: r) }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        nonisolated(unsafe) let p = peripheral
        Task { @MainActor in self.didConnect(p) }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in self.lost(id) }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in self.lost(id) }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] where s.uuid == CBUUID(string: FitnessMachine.service) {
            peripheral.discoverCharacteristics(FitnessMachine.characteristics.keys.map { CBUUID(string: $0) }, for: s)
        }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] where FitnessMachine.characteristics[c.uuid.uuidString.uppercased()] != nil {
            peripheral.setNotifyValue(true, for: c)
        }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, let kind = FitnessMachine.characteristics[characteristic.uuid.uuidString.uppercased()] else { return }
        let bytes = [UInt8](data)
        Task { @MainActor in self.received(bytes, kind: kind) }
    }
}

/// Live numbers from the connected machine, under the workout's top bar.
struct MachineStrip: View {
    let link = MachineLink.shared

    var body: some View {
        if let name = link.connectedName {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.tint)
                if let r = link.reading {
                    if let v = r.speedKmh { value(String(format: "%.1f", v), "km/h") }
                    if let v = r.paceS500 { value(Fmt.duration(v), "/500 m") }
                    if let v = r.inclinePercent { value(String(format: "%.1f", v), "%") }
                    if let v = r.cadence { value("\(Int(v))", r.kind == .bike ? "rpm" : "spm") }
                    if let v = r.strokeRate { value("\(Int(v))", "spm") }
                    if let v = r.powerW { value("\(Int(v))", "W") }
                    if let v = r.distanceM { value(v >= 1000 ? String(format: "%.2f", v / 1000) : "\(Int(v))", v >= 1000 ? "km" : "m") }
                } else {
                    Text("\(name): waiting for data").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal).padding(.vertical, 6)
            .background(.bar)
        } else if let problem = link.problem {
            Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                .padding(.horizontal).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
        }
    }

    private var icon: String {
        switch link.reading?.kind {
        case .bike: "figure.indoor.cycle"
        case .rower: "figure.rower"
        case .crossTrainer: "figure.elliptical"
        default: "figure.run.treadmill"
        }
    }

    private func value(_ v: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(v).font(.headline.monospacedDigit())
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Nearby machines to connect to.
struct MachinePicker: View {
    let link = MachineLink.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let name = link.connectedName {
                Section {
                    LabeledContent("Connected", value: name)
                    Button("Disconnect", role: .destructive) { link.disconnect() }
                }
            }
            Section {
                ForEach(link.found) { m in
                    Button { link.connect(m.id); dismiss() } label: {
                        HStack { Text(m.name); Spacer(); Image(systemName: "wifi", variableValue: min(1, max(0, Double(m.rssi + 95) / 45))) }
                    }
                    .tint(.primary)
                }
                if link.scanning { HStack { ProgressView(); Text("Looking for machines…").foregroundStyle(.secondary) } }
                else if link.found.isEmpty { Button("Look again", systemImage: "arrow.clockwise") { link.scan() } }
            } footer: {
                Text("Treadmills, bikes, rowers and cross trainers that use Bluetooth FTMS. Start the machine (or wake its screen) so it shows up. A timed set logged while connected takes the distance covered since its timer started.")
            }
            if let p = link.problem { Section { Text(p).foregroundStyle(.orange) } }
        }
        .navigationTitle("Connect machine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .onAppear { link.scan() }
        .onDisappear { link.stopScan() }
    }
}
