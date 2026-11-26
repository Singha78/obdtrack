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

/// Pilote l'adaptateur : initialisation ELM327, détection des capteurs, lecture rapide en boucle, défauts.
@MainActor
final class OBDManager: ObservableObject {
    @Published private(set) var state: LinkState = .disconnected
    @Published private(set) var status = "Déconnecté"
    @Published private(set) var values: [PID: Double] = [:]
    @Published private(set) var supported: Set<PID> = []
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var dtcs: [String]?
    @Published private(set) var elmVersion = ""
    @Published private(set) var protocolName = ""
    @Published private(set) var speedMode = ""
    /// Fréquence de mise à jour des valeurs rapides (régime, vitesse, papillon, pédale), en Hz.
    @Published private(set) var refreshHz: Double = 0
    @Published private(set) var isReadingDTC = false

    /// Appelé après chaque cycle de lecture rapide (sert à la télémétrie).
    var onCycle: (@MainActor ([PID: Double]) -> Void)?

    private var transport: ELMTransport?
    private var ble: BLETransport?
    private var pollTask: Task<Void, Never>?
    private var isCAN = true
    private var multiPID = false
    private var countSuffix = false

    var isActive: Bool { state == .connected || state == .connecting }

    private static let protocolNames: [String: String] = [
        "1": "SAE J1850 PWM", "2": "SAE J1850 VPW", "3": "ISO 9141-2 (K-line)",
        "4": "ISO 14230-4 KWP (K-line)", "5": "ISO 14230-4 KWP rapide (K-line)",
        "6": "CAN 11 bits 500 kb/s", "7": "CAN 29 bits 500 kb/s",
        "8": "CAN 11 bits 250 kb/s", "9": "CAN 29 bits 250 kb/s"
    ]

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

    // MARK: Initialisation

    private func run() async {
        guard let t = transport else { return }
        multiPID = false
        countSuffix = false
        do {
            let z = try await t.send("ATZ", timeout: 5)
            elmVersion = z.components(separatedBy: .newlines)
                .first(where: { $0.uppercased().contains("ELM") })?
                .trimmingCharacters(in: .whitespaces) ?? "ELM327"
            // Écho off, sans espaces ni en-têtes, timing adaptatif agressif, protocole auto
            for cmd in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT2", "ATSP0"] {
                _ = try? await t.send(cmd, timeout: 2)
            }

            status = "Recherche du protocole OBD…"
            let r = try await t.send("0100", timeout: 12)
            guard let bitmap = ELMParser.payload(r, header: "4100"), bitmap.count >= 4 else {
                status = "Le calculateur ne répond pas (contact mis ?)"
                return
            }
            var sup = Self.decodeBitmap(bitmap, base: 0x00)
            for base: UInt8 in [0x20, 0x40, 0x60] {
                guard sup.contains(base) else { break }
                let cmd = String(format: "01%02X", Int(base))
                let hdr = String(format: "41%02X", Int(base))
                guard let rr = try? await t.send(cmd, timeout: 3),
                      let b = ELMParser.payload(rr, header: hdr) else { break }
                sup.formUnion(Self.decodeBitmap(b, base: base))
            }
            supported = Set(PID.allCases.filter { sup.contains($0.rawValue) })

            var proto = ""
            if let dp = try? await t.send("ATDPN", timeout: 2) {
                proto = ELMParser.lines(dp).first ?? ""
                if proto.count == 2, proto.hasPrefix("A") { proto.removeFirst() }
            }
            isCAN = ["6", "7", "8", "9"].contains(proto)
            protocolName = Self.protocolNames[proto] ?? "Inconnu (\(proto))"

            status = "Optimisation de la vitesse…"
            await probeFastModes(t, proto: proto)

            status = "Connecté · \(supported.count) capteurs"
            try await pollLoop(t)
        } catch {
            if !Task.isCancelled { status = error.localizedDescription }
        }
    }

    /// Teste les modes rapides supportés par l'adaptateur et le calculateur.
    private func probeFastModes(_ t: ELMTransport, proto: String) async {
        var physical = false
        // CAN 11 bits : on parle directement au calculateur moteur (7E0) au lieu de tous les calculateurs
        if proto == "6" || proto == "8" {
            if let ok = try? await t.send("ATSH7E0", timeout: 2), ok.uppercased().contains("OK"),
               let r = try? await t.send("0100", timeout: 3),
               ELMParser.payload(r, header: "4100") != nil {
                physical = true
            } else {
                _ = try? await t.send("ATSH7DF", timeout: 2)
            }
        }
        // Plusieurs PIDs dans une seule requête (CAN uniquement)
        if physical, supported.contains(.rpm), supported.contains(.speed),
           let r = try? await t.send("010C0D", timeout: 2) {
            let m = ELMParser.multi(r)
            multiPID = m[.rpm] != nil && m[.speed] != nil
        }
        // Suffixe "nombre de réponses" : l'ELM327 répond sans attendre d'autres calculateurs
        if let probe = [PID.rpm, .speed, .coolant].first(where: { supported.contains($0) }),
           let r = try? await t.send(probe.command + "1", timeout: 2),
           ELMParser.payload(r, header: probe.header) != nil {
            countSuffix = true
        }
        var modes: [String] = []
        if physical { modes.append("adressage moteur direct") }
        if multiPID { modes.append("requêtes groupées") }
        if countSuffix { modes.append("réponse immédiate") }
        speedMode = modes.isEmpty ? "mode standard" : modes.joined(separator: ", ")
    }

    // MARK: Boucle de lecture

    /// Rapides : lus à chaque cycle. Lents : valeurs affichées, lues à tour de rôle.
    private func pollPlan() -> (fast: [PID], slow: [PID]) {
        let wanted = TileCatalog.wantedPIDs()
        var fast: [PID] = [.rpm, .speed, .throttle, .pedal, .pedalD]
        if wanted.contains(.map) { fast.append(.map) }
        if supported.contains(.pedal) { fast.removeAll { $0 == .pedalD } }
        fast = fast.filter { supported.contains($0) }
        let slow = PID.allCases.filter { wanted.contains($0) && supported.contains($0) && !fast.contains($0) }
        return (fast, slow)
    }

    private func command(for group: [PID]) -> String {
        var cmd = "01" + group.map { String(format: "%02X", Int($0.rawValue)) }.joined()
        if countSuffix { cmd += String(format: "%X", min(15, Self.expectedFrames(group))) }
        return cmd
    }

    /// Nombre de trames CAN de la réponse (1 trame = 7 octets, puis 6 + 7 + 7…).
    static func expectedFrames(_ group: [PID]) -> Int {
        let total = 1 + group.reduce(0) { $0 + 1 + $1.spec.bytes }
        if total <= 7 { return 1 }
        return 1 + Int((Double(total - 6) / 7).rounded(.up))
    }

    private func pollLoop(_ t: ELMTransport) async throws {
        var cycle = 0
        var frames = 0
        var slowIndex = 0
        var timeouts = 0
        var windowStart = Date()

        while !Task.isCancelled {
            let plan = pollPlan()
            var requests: [[PID]] = []
            if multiPID {
                if !plan.fast.isEmpty { requests.append(Array(plan.fast.prefix(6))) }
                if !plan.slow.isEmpty && cycle % 2 == 0 {
                    let chunks = stride(from: 0, to: plan.slow.count, by: 5).map {
                        Array(plan.slow[$0..<min($0 + 5, plan.slow.count)])
                    }
                    requests.append(chunks[slowIndex % chunks.count])
                    slowIndex += 1
                }
            } else {
                requests += plan.fast.map { [$0] }
                if !plan.slow.isEmpty && cycle % 2 == 0 {
                    requests.append([plan.slow[slowIndex % plan.slow.count]])
                    slowIndex += 1
                }
            }
            if requests.isEmpty {
                try await Task.sleep(nanoseconds: 300_000_000)
                continue
            }

            for group in requests {
                if Task.isCancelled { return }
                do {
                    let r = try await t.send(command(for: group), timeout: 1.0)
                    timeouts = 0
                    let parsed = ELMParser.multi(r)
                    if !parsed.isEmpty {
                        var v = values
                        for (p, b) in parsed {
                            if let x = p.decode(b) { v[p] = x }
                        }
                        values = v
                    }
                } catch OBDError.timeout {
                    timeouts += 1
                    if timeouts > 5 { status = "L'adaptateur ne répond plus" }
                }
            }

            cycle += 1
            frames += 1
            onCycle?(values)
            let dt = Date().timeIntervalSince(windowStart)
            if dt >= 1 {
                refreshHz = Double(frames) / dt
                frames = 0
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
