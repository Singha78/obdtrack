import Foundation

/// Formules de conversion SAE J1979 (A, B = octets de réponse).
enum Formula {
    case pct            // A × 100 / 255
    case temp           // A − 40
    case trim           // (A − 128) × 100 / 128
    case raw            // A
    case rawAB          // 256A + B
    case divAB(Double)  // (256A + B) / d
    case timing         // A / 2 − 64
    case ratioAB        // (256A + B) × 2 / 65536
    case o2Volt         // A / 200
    case kpa3           // 3A
    case cat            // (256A + B) / 10 − 40
    case pctAB          // (256A + B) × 100 / 255
    case torque         // A − 125
}

struct PIDSpec {
    let key: String      // identifiant stable (CSV, réglages)
    let name: String     // nom complet
    let short: String    // titre de tuile
    let unit: String
    let decimals: Int
    let bytes: Int       // nombre d'octets de données
    let formula: Formula
}

/// Capteurs OBD2 standard (mode 01) proposés par l'application.
enum PID: UInt8, CaseIterable, Identifiable {
    case load = 0x04
    case coolant = 0x05
    case stft = 0x06
    case ltft = 0x07
    case fuelPressure = 0x0A
    case map = 0x0B
    case rpm = 0x0C
    case speed = 0x0D
    case timing = 0x0E
    case iat = 0x0F
    case maf = 0x10
    case throttle = 0x11
    case o2B1S1 = 0x14
    case o2B1S2 = 0x15
    case runTime = 0x1F
    case railPressure = 0x23
    case lambdaB1S1 = 0x24
    case egr = 0x2C
    case fuelLevel = 0x2F
    case distSinceClear = 0x31
    case baro = 0x33
    case catTemp = 0x3C
    case voltage = 0x42
    case absLoad = 0x43
    case lambda = 0x44
    case relThrottle = 0x45
    case ambient = 0x46
    case throttleB = 0x47
    case pedalD = 0x49
    case pedalE = 0x4A
    case throttleCmd = 0x4C
    case ethanol = 0x52
    case pedal = 0x5A
    case oilTemp = 0x5C
    case fuelRate = 0x5E
    case torqueDemand = 0x61
    case torqueActual = 0x62
    case torqueRef = 0x63

    var id: UInt8 { rawValue }

    init?(key: String) {
        guard let p = PID.allCases.first(where: { $0.spec.key == key }) else { return nil }
        self = p
    }

    /// Commande envoyée à l'ELM327, ex. "010C"
    var command: String { String(format: "01%02X", Int(rawValue)) }

    /// En-tête attendu dans la réponse, ex. "410C"
    var header: String { String(format: "41%02X", Int(rawValue)) }

    var spec: PIDSpec {
        switch self {
        case .load: return PIDSpec(key: "load", name: "Charge moteur calculée", short: "Charge", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .coolant: return PIDSpec(key: "coolant", name: "Température eau", short: "Eau", unit: "°C", decimals: 0, bytes: 1, formula: .temp)
        case .stft: return PIDSpec(key: "stft", name: "Correction carburant court terme", short: "Correction CT", unit: "%", decimals: 1, bytes: 1, formula: .trim)
        case .ltft: return PIDSpec(key: "ltft", name: "Correction carburant long terme", short: "Correction LT", unit: "%", decimals: 1, bytes: 1, formula: .trim)
        case .fuelPressure: return PIDSpec(key: "fuel_pressure", name: "Pression carburant", short: "P. carburant", unit: "kPa", decimals: 0, bytes: 1, formula: .kpa3)
        case .map: return PIDSpec(key: "map", name: "Pression collecteur (absolue)", short: "Collecteur", unit: "kPa", decimals: 0, bytes: 1, formula: .raw)
        case .rpm: return PIDSpec(key: "rpm", name: "Régime moteur", short: "Régime", unit: "tr/min", decimals: 0, bytes: 2, formula: .divAB(4))
        case .speed: return PIDSpec(key: "speed", name: "Vitesse véhicule", short: "Vitesse", unit: "km/h", decimals: 0, bytes: 1, formula: .raw)
        case .timing: return PIDSpec(key: "timing", name: "Avance à l'allumage", short: "Avance", unit: "°", decimals: 1, bytes: 1, formula: .timing)
        case .iat: return PIDSpec(key: "iat", name: "Température admission", short: "Admission", unit: "°C", decimals: 0, bytes: 1, formula: .temp)
        case .maf: return PIDSpec(key: "maf", name: "Débit d'air (débitmètre)", short: "Débit d'air", unit: "g/s", decimals: 1, bytes: 2, formula: .divAB(100))
        case .throttle: return PIDSpec(key: "throttle", name: "Position papillon", short: "Papillon", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .o2B1S1: return PIDSpec(key: "o2_b1s1_v", name: "Sonde O2 amont (tension)", short: "Sonde amont", unit: "V", decimals: 2, bytes: 2, formula: .o2Volt)
        case .o2B1S2: return PIDSpec(key: "o2_b1s2_v", name: "Sonde O2 aval (tension)", short: "Sonde aval", unit: "V", decimals: 2, bytes: 2, formula: .o2Volt)
        case .runTime: return PIDSpec(key: "run_time", name: "Temps depuis démarrage", short: "Moteur tournant", unit: "s", decimals: 0, bytes: 2, formula: .rawAB)
        case .railPressure: return PIDSpec(key: "rail_pressure", name: "Pression rampe carburant", short: "P. rampe", unit: "bar", decimals: 1, bytes: 2, formula: .divAB(10))
        case .lambdaB1S1: return PIDSpec(key: "lambda_b1s1", name: "Lambda mesuré (sonde large bande)", short: "Lambda mesuré", unit: "λ", decimals: 3, bytes: 4, formula: .ratioAB)
        case .egr: return PIDSpec(key: "egr", name: "Commande EGR", short: "EGR", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .fuelLevel: return PIDSpec(key: "fuel_level", name: "Niveau carburant", short: "Carburant", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .distSinceClear: return PIDSpec(key: "dist_since_clear", name: "Distance depuis effacement défauts", short: "Dist. effacement", unit: "km", decimals: 0, bytes: 2, formula: .rawAB)
        case .baro: return PIDSpec(key: "baro", name: "Pression atmosphérique", short: "P. atmo", unit: "kPa", decimals: 0, bytes: 1, formula: .raw)
        case .catTemp: return PIDSpec(key: "cat_temp", name: "Température catalyseur", short: "Catalyseur", unit: "°C", decimals: 0, bytes: 2, formula: .cat)
        case .voltage: return PIDSpec(key: "voltage", name: "Tension calculateur", short: "Batterie", unit: "V", decimals: 1, bytes: 2, formula: .divAB(1000))
        case .absLoad: return PIDSpec(key: "abs_load", name: "Charge absolue", short: "Charge abs.", unit: "%", decimals: 0, bytes: 2, formula: .pctAB)
        case .lambda: return PIDSpec(key: "lambda_cmd", name: "Lambda commandé", short: "Lambda cmd", unit: "λ", decimals: 2, bytes: 2, formula: .ratioAB)
        case .relThrottle: return PIDSpec(key: "rel_throttle", name: "Papillon relatif", short: "Papillon rel.", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .ambient: return PIDSpec(key: "ambient", name: "Température extérieure", short: "Extérieur", unit: "°C", decimals: 0, bytes: 1, formula: .temp)
        case .throttleB: return PIDSpec(key: "throttle_b", name: "Papillon absolu B", short: "Papillon B", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .pedalD: return PIDSpec(key: "pedal_d", name: "Pédale accélérateur (capteur D)", short: "Pédale D", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .pedalE: return PIDSpec(key: "pedal_e", name: "Pédale accélérateur (capteur E)", short: "Pédale E", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .throttleCmd: return PIDSpec(key: "throttle_cmd", name: "Commande moteur de papillon", short: "Papillon cmd", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .ethanol: return PIDSpec(key: "ethanol", name: "Taux d'éthanol", short: "Éthanol", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .pedal: return PIDSpec(key: "pedal", name: "Pédale accélérateur (relative)", short: "Pédale", unit: "%", decimals: 0, bytes: 1, formula: .pct)
        case .oilTemp: return PIDSpec(key: "oil_temp", name: "Température huile", short: "Huile", unit: "°C", decimals: 0, bytes: 1, formula: .temp)
        case .fuelRate: return PIDSpec(key: "fuel_rate", name: "Consommation instantanée", short: "Conso", unit: "L/h", decimals: 1, bytes: 2, formula: .divAB(20))
        case .torqueDemand: return PIDSpec(key: "torque_demand", name: "Couple demandé conducteur", short: "Couple dem.", unit: "%", decimals: 0, bytes: 1, formula: .torque)
        case .torqueActual: return PIDSpec(key: "torque_actual", name: "Couple réel moteur", short: "Couple", unit: "%", decimals: 0, bytes: 1, formula: .torque)
        case .torqueRef: return PIDSpec(key: "torque_ref", name: "Couple de référence", short: "Couple réf.", unit: "Nm", decimals: 0, bytes: 2, formula: .rawAB)
        }
    }

    /// Conversion des octets de réponse en valeur physique.
    func decode(_ b: [UInt8]) -> Double? {
        let s = spec
        guard b.count >= min(s.bytes, 2), let first = b.first else { return nil }
        let a = Double(first)
        let ab = b.count >= 2 ? Double(b[0]) * 256 + Double(b[1]) : a
        switch s.formula {
        case .pct: return a * 100 / 255
        case .temp: return a - 40
        case .trim: return (a - 128) * 100 / 128
        case .raw: return a
        case .rawAB: return ab
        case .divAB(let d): return ab / d
        case .timing: return a / 2 - 64
        case .ratioAB: return ab * 2 / 65536
        case .o2Volt: return a / 200
        case .kpa3: return a * 3
        case .cat: return ab / 10 - 40
        case .pctAB: return ab * 100 / 255
        case .torque: return a - 125
        }
    }

    /// Opération inverse, utilisée par le mode démo.
    func encode(_ v: Double) -> [UInt8] {
        func one(_ x: Double) -> [UInt8] { [UInt8(clamping: Int(x.rounded()))] }
        func two(_ x: Double) -> [UInt8] {
            let n = UInt16(clamping: Int(x.rounded()))
            return [UInt8(n >> 8), UInt8(n & 0xFF)]
        }
        var out: [UInt8]
        switch spec.formula {
        case .pct: out = one(v * 255 / 100)
        case .temp: out = one(v + 40)
        case .trim: out = one(v * 128 / 100 + 128)
        case .raw: out = one(v)
        case .rawAB: out = two(v)
        case .divAB(let d): out = two(v * d)
        case .timing: out = one((v + 64) * 2)
        case .ratioAB: out = two(v * 65536 / 2)
        case .o2Volt: out = one(v * 200)
        case .kpa3: out = one(v / 3)
        case .cat: out = two((v + 40) * 10)
        case .pctAB: out = two(v * 255 / 100)
        case .torque: out = one(v + 125)
        }
        while out.count < spec.bytes { out.append(out.count == 1 ? 0xFF : 0x80) }
        return Array(out.prefix(spec.bytes))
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

    /// Réponse à une requête d'un ou plusieurs PIDs (ex. "010C0D11") : PID → octets.
    static func multi(_ r: String) -> [PID: [UInt8]] {
        guard let data = payload(r, header: "41") else { return [:] }
        var out: [PID: [UInt8]] = [:]
        var i = 0
        while i < data.count, let p = PID(rawValue: data[i]) {
            let n = p.spec.bytes
            guard i + n < data.count else { break }
            out[p] = Array(data[(i + 1)...(i + n)])
            i += 1 + n
        }
        return out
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
