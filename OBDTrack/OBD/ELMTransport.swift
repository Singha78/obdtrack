import Foundation
import Network

enum LinkState: Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)
}

enum OBDError: LocalizedError {
    case timeout
    case notConnected

    var errorDescription: String? {
        switch self {
        case .timeout: return "Pas de réponse de l'adaptateur"
        case .notConnected: return "Adaptateur non connecté"
        }
    }
}

/// Classe de base : file de commandes ELM327 (une commande à la fois, réponse terminée par ">").
/// Tout l'état est manipulé sur la file principale.
class ELMTransport: NSObject {
    var onStateChange: ((LinkState) -> Void)?
    private(set) var state: LinkState = .disconnected

    private var buffer = ""
    private var pending: CheckedContinuation<String, Error>?
    private var pendingID = 0
    private var queue: [(cmd: String, timeout: TimeInterval, cont: CheckedContinuation<String, Error>)] = []

    // À surcharger
    func connect() {}
    func writeRaw(_ data: Data) {}

    func disconnect() {
        setState(.disconnected)
    }

    func setState(_ s: LinkState) {
        DispatchQueue.main.async {
            self.state = s
            switch s {
            case .disconnected, .failed: self.failAll(OBDError.notConnected)
            default: break
            }
            self.onStateChange?(s)
        }
    }

    /// Envoie une commande et attend la réponse complète.
    func send(_ command: String, timeout: TimeInterval = 2.0) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                guard self.state == .connected else {
                    cont.resume(throwing: OBDError.notConnected)
                    return
                }
                self.queue.append((command, timeout, cont))
                self.pump()
            }
        }
    }

    private func pump() {
        guard pending == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        pending = item.cont
        pendingID += 1
        let id = pendingID
        buffer = ""
        writeRaw(Data((item.cmd + "\r").utf8))
        DispatchQueue.main.asyncAfter(deadline: .now() + item.timeout) { [weak self] in
            guard let self, self.pendingID == id, let p = self.pending else { return }
            self.pending = nil
            p.resume(throwing: OBDError.timeout)
            self.pump()
        }
    }

    /// Appelé par les sous-classes (sur la file principale) quand des octets arrivent.
    func didReceive(_ data: Data) {
        buffer += String(decoding: data, as: UTF8.self)
        guard buffer.contains(">") else { return }
        let raw = buffer
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        guard let p = pending else { return }
        pending = nil
        p.resume(returning: raw)
        pump()
    }

    private func failAll(_ error: Error) {
        if let p = pending {
            pending = nil
            p.resume(throwing: error)
        }
        let q = queue
        queue.removeAll()
        q.forEach { $0.cont.resume(throwing: error) }
    }
}

// MARK: - Adaptateur WiFi (ELM327 WiFi : 192.168.0.10:35000 par défaut)

final class WiFiTransport: ELMTransport {
    private let host: String
    private let port: UInt16
    private var connection: NWConnection?

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        super.init()
    }

    override func connect() {
        setState(.connecting)
        guard let p = NWEndpoint.Port(rawValue: port) else {
            setState(.failed("Port invalide"))
            return
        }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
        connection = c
        c.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                self.setState(.connected)
                self.receive()
            case .failed(let e):
                self.setState(.failed(e.localizedDescription))
            case .waiting(let e):
                self.setState(.failed("WiFi de l'adaptateur introuvable (\(e.localizedDescription))"))
            case .cancelled:
                self.setState(.disconnected)
            default:
                break
            }
        }
        c.start(queue: .main)
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.didReceive(data) }
            if isComplete || error != nil {
                self.setState(.disconnected)
                return
            }
            self.receive()
        }
    }

    override func writeRaw(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    override func disconnect() {
        connection?.cancel()
        connection = nil
        super.disconnect()
    }
}

// MARK: - Mode démo : simule un ELM327 branché sur un moteur turbo

final class DemoTransport: ELMTransport {
    private var t0 = Date()

    override func connect() {
        setState(.connecting)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.t0 = Date()
            self.setState(.connected)
        }
    }

    override func writeRaw(_ data: Data) {
        let cmd = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let reply = response(for: cmd)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            self.didReceive(Data((reply + "\r\r>").utf8))
        }
    }

    private func response(for cmd: String) -> String {
        if cmd.hasPrefix("AT") {
            switch cmd {
            case "ATZ": return "ELM327 v1.5 (démo)"
            case "ATDPN": return "A6"
            default: return "OK"
            }
        }
        switch cmd {
        case "03": return "4302013304 20"
        case "04": return "44"
        default: break
        }
        guard cmd.hasPrefix("01") else { return "?" }
        var hex = String(cmd.dropFirst(2))
        if hex.count % 2 == 1 { hex.removeLast() } // suffixe "nombre de réponses"
        let codes = ELMParser.bytes(hex)
        if codes.count == 1, [0x00, 0x20, 0x40, 0x60].contains(codes[0]) {
            return String(format: "41%02XFFFFFFF", Int(codes[0])) + (codes[0] == 0x60 ? "E" : "F")
        }
        var out = "41"
        for c in codes {
            guard let pid = PID(rawValue: c) else { continue }
            out += String(format: "%02X", Int(c)) + pid.encode(simulatedValue(pid)).map { String(format: "%02X", Int($0)) }.joined()
        }
        return out == "41" ? "NO DATA" : out
    }

    private func simulatedValue(_ pid: PID) -> Double {
        let t = Date().timeIntervalSince(t0)
        // Cycle de 12 s : accélération pleine charge puis freinage
        let phase = t.truncatingRemainder(dividingBy: 12) / 12
        let accel = phase < 0.7
        let rpm = accel ? 2500 + 4600 * (phase / 0.7) : 7100 - 4600 * ((phase - 0.7) / 0.3)
        switch pid {
        case .rpm: return rpm
        case .speed: return 60 + 45 * (1 - cos(2 * .pi * t / 36))
        case .throttle, .relThrottle, .throttleB, .throttleCmd: return accel ? 96 : 4
        case .pedal: return accel ? 100 : 0
        case .pedalD, .pedalE: return accel ? 80 : 15
        case .load, .absLoad: return accel ? 88 : 18
        case .map: return accel ? 100 + 80 * min(1, phase / 0.3) : 35
        case .baro: return 101
        case .coolant: return min(92, 55 + t / 2)
        case .oilTemp: return min(108, 50 + t / 3)
        case .iat: return 31
        case .ambient: return 12
        case .maf: return rpm / 7000 * (accel ? 160 : 25)
        case .timing: return accel ? 14 : 28
        case .stft: return accel ? -2 : 3
        case .ltft: return 1.6
        case .fuelLevel: return 62
        case .voltage: return 14.1
        case .lambda: return accel ? 0.82 : 1.0
        case .lambdaB1S1: return accel ? 0.84 : 1.0 + 0.02 * sin(t * 6)
        case .o2B1S1: return 0.45 + 0.4 * sin(t * 6)
        case .o2B1S2: return 0.7
        case .catTemp: return accel ? 780 : 620
        case .fuelRate: return rpm / 7000 * (accel ? 35 : 4)
        case .torqueDemand: return accel ? 95 : 0
        case .torqueActual: return accel ? 90 : 5
        case .torqueRef: return 320
        case .railPressure: return 55
        case .fuelPressure: return 300
        case .ethanol: return 10
        case .egr: return 0
        case .runTime: return t
        case .distSinceClear: return 1234
        }
    }
}
