import Foundation
import CoreBluetooth

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
}

/// Adaptateur ELM327 Bluetooth Low Energy (seul Bluetooth utilisable sur iPhone).
final class BLETransport: ELMTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    var onDevicesChanged: (([DiscoveredDevice]) -> Void)?
    var targetID: UUID?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var seen: [UUID: (peripheral: CBPeripheral, device: DiscoveredDevice)] = [:]
    private var wantScan = false
    private var wantConnect = false
    private var pendingServices = 0

    /// Couples service / lecture / écriture des adaptateurs les plus courants.
    private static let preferredPairs: [(service: CBUUID, rx: CBUUID, tx: CBUUID)] = [
        (CBUUID(string: "FFF0"), CBUUID(string: "FFF1"), CBUUID(string: "FFF2")),
        (CBUUID(string: "FFE0"), CBUUID(string: "FFE1"), CBUUID(string: "FFE1")),
        (CBUUID(string: "18F0"), CBUUID(string: "2AF0"), CBUUID(string: "2AF1")),
        (CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"),
         CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
         CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"))
    ]

    private static let ignoredServices: Set<CBUUID> = [
        CBUUID(string: "1800"), CBUUID(string: "1801"), CBUUID(string: "180A"), CBUUID(string: "180F")
    ]

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Recherche

    func startScan() {
        wantScan = true
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        wantScan = false
        if central.state == .poweredOn { central.stopScan() }
    }

    // MARK: Connexion

    override func connect() {
        guard let id = targetID else {
            setState(.failed("Choisis un adaptateur dans Réglages"))
            return
        }
        wantConnect = true
        setState(.connecting)
        guard central.state == .poweredOn else { return } // reprise dans centralManagerDidUpdateState
        let p = seen[id]?.peripheral ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let p else {
            setState(.failed("Adaptateur introuvable, relance la recherche"))
            return
        }
        stopScan()
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
    }

    override func disconnect() {
        wantConnect = false
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        rx = nil
        tx = nil
        super.disconnect()
    }

    override func writeRaw(_ data: Data) {
        guard let p = peripheral, let tx else { return }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let maxLen = max(20, p.maximumWriteValueLength(for: type))
        var offset = 0
        while offset < data.count {
            let end = min(offset + maxLen, data.count)
            p.writeValue(data.subdata(in: offset..<end), for: tx, type: type)
            offset = end
        }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantScan { startScan() }
            if wantConnect && peripheral == nil { connect() }
        case .poweredOff:
            setState(.failed("Bluetooth désactivé"))
        case .unauthorized:
            setState(.failed("Bluetooth refusé : Réglages iPhone > OBD Track"))
        case .unsupported:
            setState(.failed("Bluetooth LE non supporté"))
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        guard !name.isEmpty else { return }
        let device = DiscoveredDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        seen[peripheral.identifier] = (peripheral, device)
        onDevicesChanged?(seen.values.map { $0.device }.sorted { $0.rssi > $1.rssi })
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        rx = nil
        tx = nil
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        setState(.failed(error?.localizedDescription ?? "Connexion impossible"))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        self.peripheral = nil
        setState(.disconnected)
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        pendingServices = services.count
        guard !services.isEmpty else {
            setState(.failed("Aucun service trouvé sur l'adaptateur"))
            return
        }
        services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        pendingServices -= 1
        if pendingServices <= 0 { bindCharacteristics(peripheral) }
    }

    private func bindCharacteristics(_ peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        for pair in Self.preferredPairs {
            if let s = services.first(where: { $0.uuid == pair.service }),
               let chars = s.characteristics,
               let r = chars.first(where: { $0.uuid == pair.rx }),
               let t = chars.first(where: { $0.uuid == pair.tx }) {
                rx = r
                tx = t
                break
            }
        }
        if rx == nil {
            for s in services where !Self.ignoredServices.contains(s.uuid) {
                let chars = s.characteristics ?? []
                if let r = chars.first(where: { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }),
                   let t = chars.first(where: { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }) {
                    rx = r
                    tx = t
                    break
                }
            }
        }
        guard let rx, tx != nil else {
            setState(.failed("Adaptateur non reconnu comme ELM327"))
            return
        }
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            setState(.failed(error.localizedDescription))
            return
        }
        if characteristic == rx && characteristic.isNotifying {
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: "bleDeviceID")
            setState(.connected)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic == rx, let v = characteristic.value else { return }
        didReceive(v)
    }
}
