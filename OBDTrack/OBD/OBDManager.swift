import Foundation
import Combine

enum ConnectionKind: String, CaseIterable, Identifiable {
    case ble, wifi, demo
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ble: return "Bluetooth"
        case .wifi: return "WiFi"
        case .demo: return "Démo"
        }
    }
}

/// Pilote l'adaptateur : initialisation ELM327, détection des capteurs, lecture en boucle, défauts.
@MainActor
final class OBDManager: ObservableObject {
    @Published private(set) var state: LinkState = .disconnected
    @Published private(set) var status = "Déconnecté"
    @Published private(set) var values: [PID: Double] = [:]
    @Published private(set) var supported: Set<PID> = []
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var dtcs: [String]?
    @Published private(set) var elmVersion = ""
    @Published private(set) var refreshHz: Double = 0
    @Published private(set) var isReadingDTC = false

    private var transport: ELMTransport?
    private var ble: BLETransport?
    private var pollTask: Task<Void, Never>?
    private var isCAN = true

    var isActive: Bool { state == .connected || state == .connecting }

    private var bleTransport: BLETransport {
        if let ble { return ble }
        let b = BLETransport()
        b.onDevicesChanged = { [weak self] list in
            Task { @MainActor in self?.devices = list }
        }
        ble = b
        return b
    }

    // MARK: Recherche Bluetooth

    func startScan() { bleTransport.startScan() }
    func stopScan() { ble?.stopScan() }

    // MARK: Connexion

    func connectWithSavedSettings() {
        let d = UserDefaults.standard
        let kind = ConnectionKind(rawValue: d.string(forKey: "connKind") ?? "demo") ?? .demo
        let host = d.string(forKey: "wifiHost") ?? "192.168.0.10"
        let port = d.object(forKey: "wifiPort") as? Int ?? 35000
        let id = d.string(forKey: "bleDeviceID").flatMap { UUID(uuidString: $0) }
        connect(kind: kind, host: host, port: port, deviceID: id)
    }

    func connect(kind: ConnectionKind, host: String, port: Int, deviceID: UUID?) {
        disconnect()
        let t: ELMTransport
        switch kind {
        case .demo:
            t = DemoTransport()
        case .wifi:
            t = WiFiTransport(host: host, port: UInt16(clamping: port))
        case .ble:
            guard let deviceID else {
                status = "Choisis un adaptateur dans Réglages"
                return
            }
            let b = bleTransport
            b.targetID = deviceID
            t = b
        }
        t.onStateChange = { [weak self, weak t] s in
            Task { @MainActor in
                guard let self, let t, self.transport === t else { return }
                self.handle(s)
            }
        }
        transport = t
        status = "Connexion…"
        t.connect()
    }

    func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        transport?.disconnect()
        transport = nil
        state = .disconnected
        status = "Déconnecté"
        values = [:]
        refreshHz = 0
    }

    private func handle(_ s: LinkState) {
        state = s
        switch s {
        case .connecting:
            status = "Connexion…"
        case .connected:
            status = "Initialisation ELM327…"
            pollTask?.cancel()
            pollTask = Task { [weak self] in await self?.run() }
        case .disconnected:
            status = "Déconnecté"
            pollTask?.cancel()
            values = [:]
        case .failed(let m):
            status = m
            pollTask?.cancel()
        }
    }

    // MARK: Initialisation puis boucle de lecture

    private func run() async {
        guard let t = transport else { return }
        do {
            let z = try await t.send("ATZ", timeout: 5)
            elmVersion = z.components(separatedBy: .newlines)
                .first(where: { $0.uppercased().contains("ELM") })?
                .trimmingCharacters(in: .whitespaces) ?? "ELM327"
            for cmd in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT1", "ATSP0"] {
                _ = try? await t.send(cmd, timeout: 2)
            }

            status = "Recherche du protocole OBD…"
            let r = try await t.send("0100", timeout: 12)
            guard let bitmap = ELMParser.payload(r, header: "4100"), bitmap.count >= 4 else {
                status = "Le calculateur ne répond pas (contact mis ?)"
                return
            }
            var sup = Self.decodeBitmap(bitmap, base: 0x00)
            if sup.contains(0x20), let r2 = try? await t.send("0120", timeout: 3),
               let b2 = ELMParser.payload(r2, header: "4120") {
                sup.formUnion(Self.decodeBitmap(b2, base: 0x20))
            }
            if sup.contains(0x40), let r3 = try? await t.send("0140", timeout: 3),
               let b3 = ELMParser.payload(r3, header: "4140") {
                sup.formUnion(Self.decodeBitmap(b3, base: 0x40))
            }
            supported = Set(PID.allCases.filter { sup.contains($0.rawValue) })

            if let dp = try? await t.send("ATDPN", timeout: 2) {
                var code = ELMParser.lines(dp).first ?? ""
                if code.count == 2, code.hasPrefix("A") { code.removeFirst() }
                isCAN = ["6", "7", "8", "9", "A", "B", "C"].contains(code)
            }

            status = "Connecté · \(supported.count) capteurs"
            try await pollLoop(t)
        } catch {
            if !Task.isCancelled { status = error.localizedDescription }
        }
    }

    private func pollLoop(_ t: ELMTransport) async throws {
        let fast = PID.allCases.filter { $0.isFast && supported.contains($0) }
        let slow = PID.allCases.filter { !$0.isFast && supported.contains($0) }
        var cycle = 0
        var count = 0
        var windowStart = Date()
        var timeouts = 0

        while !Task.isCancelled {
            var batch = fast
            if !slow.isEmpty { batch.append(slow[cycle % slow.count]) }
            if batch.isEmpty {
                try await Task.sleep(nanoseconds: 500_000_000)
                continue
            }
            for p in batch {
                if Task.isCancelled { return }
                do {
                    let r = try await t.send(p.command, timeout: 1.0)
                    timeouts = 0
                    if let b = ELMParser.payload(r, header: p.header), let v = p.decode(b) {
                        values[p] = v
                    }
                    count += 1
                } catch OBDError.timeout {
                    timeouts += 1
                    if timeouts > 5 { status = "L'adaptateur ne répond plus" }
                }
            }
            cycle += 1
            let dt = Date().timeIntervalSince(windowStart)
            if dt > 2 {
                refreshHz = Double(count) / dt
                count = 0
                windowStart = Date()
                if timeouts == 0 { status = "Connecté · \(supported.count) capteurs" }
            }
        }
    }

    static func decodeBitmap(_ b: [UInt8], base: UInt8) -> Set<UInt8> {
        var s = Set<UInt8>()
        for (i, byte) in b.prefix(4).enumerated() {
            for bit in 0..<8 where byte & (UInt8(0x80) >> bit) != 0 {
                s.insert(base + UInt8(i * 8 + bit + 1))
            }
        }
        return s
    }

    // MARK: Codes défaut

    func readDTCs() async {
        guard let t = transport, state == .connected else {
            status = "Connecte d'abord l'adaptateur"
            return
        }
        isReadingDTC = true
        defer { isReadingDTC = false }
        do {
            let r = try await t.send("03", timeout: 6)
            dtcs = ELMParser.dtcs(r, isCAN: isCAN)
        } catch {
            status = "Lecture des défauts impossible"
        }
    }

    func clearDTCs() async {
        guard let t = transport, state == .connected else { return }
        _ = try? await t.send("04", timeout: 6)
        await readDTCs()
    }
}
