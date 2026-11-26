import Foundation

/// Capteurs OBD2 (mode 01) lus par l'application.
enum PID: UInt8, CaseIterable, Identifiable {
    case load = 0x04
    case coolant = 0x05
    case stft = 0x06
    case ltft = 0x07
    case map = 0x0B
    case rpm = 0x0C
    case speed = 0x0D
    case timing = 0x0E
    case iat = 0x0F
    case maf = 0x10
    case throttle = 0x11
    case fuelLevel = 0x2F
    case baro = 0x33
    case voltage = 0x42
    case lambda = 0x44
    case oilTemp = 0x5C

    var id: UInt8 { rawValue }

    /// Commande envoyée à l'ELM327, ex. "010C"
    var command: String { String(format: "01%02X", Int(rawValue)) }

    /// En-tête attendu dans la réponse, ex. "410C"
    var header: String { String(format: "41%02X", Int(rawValue)) }

    var name: String {
        switch self {
        case .load: return "Charge moteur"
        case .coolant: return "Température eau"
        case .stft: return "Correction court terme"
        case .ltft: return "Correction long terme"
        case .map: return "Pression collecteur"
        case .rpm: return "Régime"
        case .speed: return "Vitesse"
        case .timing: return "Avance allumage"
        case .iat: return "Température admission"
        case .maf: return "Débit d'air"
        case .throttle: return "Papillon"
        case .fuelLevel: return "Niveau carburant"
        case .baro: return "Pression atmosphérique"
        case .voltage: return "Tension batterie"
        case .lambda: return "Lambda commandé"
        case .oilTemp: return "Température huile"
        }
    }

    /// Les capteurs "rapides" sont lus à chaque cycle, les autres à tour de rôle.
    var isFast: Bool {
        switch self {
        case .rpm, .speed, .throttle, .map: return true
        default: return false
        }
    }

    /// Conversion des octets de réponse en valeur physique (formules SAE J1979).
    func decode(_ b: [UInt8]) -> Double? {
        guard let first = b.first else { return nil }
        let a = Double(first)
        let ab: Double? = b.count >= 2 ? Double(b[0]) * 256 + Double(b[1]) : nil
        switch self {
        case .load, .throttle, .fuelLevel: return a * 100 / 255
        case .coolant, .iat, .oilTemp: return a - 40
        case .stft, .ltft: return (a - 128) * 100 / 128
        case .map, .baro, .speed: return a
        case .rpm: return ab.map { $0 / 4 }
        case .timing: return a / 2 - 64
        case .maf: return ab.map { $0 / 100 }
        case .voltage: return ab.map { $0 / 1000 }
        case .lambda: return ab.map { $0 * 2 / 65536 }
        }
    }

    /// Opération inverse, utilisée par le mode démo pour fabriquer des réponses.
    func encode(_ v: Double) -> [UInt8] {
        func one(_ x: Double) -> [UInt8] { [UInt8(clamping: Int(x.rounded()))] }
        func two(_ x: Double) -> [UInt8] {
            let n = UInt16(clamping: Int(x.rounded()))
            return [UInt8(n >> 8), UInt8(n & 0xFF)]
        }
        switch self {
        case .load, .throttle, .fuelLevel: return one(v * 255 / 100)
        case .coolant, .iat, .oilTemp: return one(v + 40)
        case .stft, .ltft: return one(v * 128 / 100 + 128)
        case .map, .baro, .speed: return one(v)
        case .rpm: return two(v * 4)
        case .timing: return one((v + 64) * 2)
        case .maf: return two(v * 100)
        case .voltage: return two(v * 1000)
        case .lambda: return two(v * 65536 / 2)
        }
    }
}

/// Lecture des réponses texte de l'ELM327.
enum ELMParser {
    static func lines(_ r: String) -> [String] {
        r.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("SEARCHING") && !$0.hasPrefix("BUSINIT") }
    }

    static func bytes(_ hex: String) -> [UInt8] {
        let chars = Array(hex.filter { $0.isHexDigit })
        var out: [UInt8] = []
        var i = 0
        while i + 1 < chars.count {
            if let v = UInt8(String(chars[i...i + 1]), radix: 16) { out.append(v) }
            i += 2
        }
        return out
    }

    /// Ligne de trame multiple ISO-TP, ex. "0:410C1AF8"
    static func isFrameLine(_ l: String) -> Bool {
        guard let c = l.firstIndex(of: ":") else { return false }
        let prefix = l[..<c]
        return !prefix.isEmpty && prefix.count <= 2 && prefix.allSatisfy { $0.isHexDigit }
    }

    static func afterColon(_ l: String) -> String {
        guard let c = l.firstIndex(of: ":") else { return l }
        return String(l[l.index(after: c)...])
    }

    /// Octets de données qui suivent l'en-tête (ex. "410C"), ou nil si absent.
    static func payload(_ r: String, header: String) -> [UInt8]? {
        let ls = lines(r)
        let framed = ls.filter { isFrameLine($0) }
        if !framed.isEmpty {
            let joined = framed.map { afterColon($0) }.joined()
            guard let range = joined.range(of: header) else { return nil }
            return bytes(String(joined[range.upperBound...]))
        }
        for l in ls where l.hasPrefix(header) {
            return bytes(String(l.dropFirst(header.count)))
        }
        return nil
    }

    /// Codes défaut (mode 03), ex. ["P0133", "P0420"].
    static func dtcs(_ r: String, isCAN: Bool) -> [String] {
        let ls = lines(r)
        var data: [UInt8] = []
        let framed = ls.filter { isFrameLine($0) }
        if !framed.isEmpty {
            let joined = framed.map { afterColon($0) }.joined()
            if let range = joined.range(of: "43") {
                data = bytes(String(joined[range.upperBound...]))
                if isCAN, !data.isEmpty { data.removeFirst() }
            }
        } else {
            for l in ls where l.hasPrefix("43") {
                var b = bytes(String(l.dropFirst(2)))
                if isCAN, !b.isEmpty { b.removeFirst() }
                data += b
            }
        }
        let letters = ["P", "C", "B", "U"]
        var codes: [String] = []
        var i = 0
        while i + 1 < data.count {
            let b1 = data[i], b2 = data[i + 1]
            i += 2
            if b1 == 0 && b2 == 0 { continue }
            let code = letters[Int(b1 >> 6)]
                + String(Int((b1 >> 4) & 0x3))
                + String(format: "%X%X%X", Int(b1 & 0xF), Int(b2 >> 4), Int(b2 & 0xF))
            if !codes.contains(code) { codes.append(code) }
        }
        return codes
    }
}
