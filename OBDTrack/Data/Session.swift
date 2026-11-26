import Foundation
import SwiftUI

struct Lap: Codable, Identifiable, Hashable {
    var id: Int { number }
    let number: Int
    let time: Double
    let maxSpeed: Double
    /// Instant de départ du tour, en secondes depuis le début de la session.
    let startOffset: Double
}

struct Sample: Codable {
    let t: Double
    let lat: Double
    let lon: Double
    let gpsSpeed: Double
    let rpm: Double?
    let throttle: Double?
    let obdSpeed: Double?
    let coolant: Double?
    let lap: Int
}

/// Point de télémétrie moteur (fréquence OBD), avec la dernière position GPS connue.
struct EngineSample: Codable {
    let t: Double
    let lap: Int
    let lat: Double?
    let lon: Double?
    let gs: Double?          // vitesse GPS km/h
    let v: [String: Double]  // clé PID -> valeur
}

struct Session: Codable, Identifiable {
    let id: UUID
    let date: Date
    var track: String
    var laps: [Lap]
    var samples: [Sample]
    var line: FinishLine?
    var engine: [EngineSample]?

    var bestLap: Lap? { laps.min { $0.time < $1.time } }
    var maxSpeed: Double { samples.map(\.gpsSpeed).max() ?? 0 }
    var duration: Double { samples.last?.t ?? 0 }
}

/// Sessions enregistrées en JSON dans Documents/Sessions (visibles dans l'app Fichiers).
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    private let dir: URL

    init() {
        dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in try? dec.decode(Session.self, from: Data(contentsOf: url)) }
            .sorted { $0.date > $1.date }
    }

    func save(_ s: Session) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(s) {
            try? data.write(to: fileURL(for: s), options: .atomic)
        }
        sessions.removeAll { $0.id == s.id }
        sessions.insert(s, at: 0)
    }

    func delete(at offsets: IndexSet) {
        for i in offsets { try? FileManager.default.removeItem(at: fileURL(for: sessions[i])) }
        sessions.remove(atOffsets: offsets)
    }

    private func fileURL(for s: Session) -> URL {
        dir.appendingPathComponent("\(s.id.uuidString).json")
    }

    /// Export CSV (télémétrie moteur à la fréquence OBD) pour Excel, Python, MoTeC…
    func exportCSV(_ s: Session) -> URL? {
        func f(_ v: Double?, _ d: Int) -> String {
            guard let v else { return "" }
            return String(format: "%.\(d)f", v)
        }
        var out: String
        if let e = s.engine, !e.isEmpty {
            var present = Set<String>()
            for x in e { present.formUnion(x.v.keys) }
            let keys = PID.allCases.map { $0.spec.key }.filter { present.contains($0) }
            out = (["time_s", "lap", "lat", "lon", "gps_speed_kmh"] + keys).joined(separator: ",") + "\n"
            for x in e {
                let row = [f(x.t, 3), String(x.lap), f(x.lat, 7), f(x.lon, 7), f(x.gs, 1)]
                    + keys.map { f(x.v[$0], 3) }
                out += row.joined(separator: ",") + "\n"
            }
        } else {
            out = "time_s,lap,lat,lon,gps_speed_kmh,speed,rpm,throttle,coolant\n"
            for x in s.samples {
                let row = [f(x.t, 3), String(x.lap), f(x.lat, 7), f(x.lon, 7), f(x.gpsSpeed, 1),
                           f(x.obdSpeed, 0), f(x.rpm, 0), f(x.throttle, 1), f(x.coolant, 0)]
                out += row.joined(separator: ",") + "\n"
            }
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmm"
        let name = s.track.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("OBDTrack_\(name.isEmpty ? "Session" : name)_\(df.string(from: s.date)).csv")
        do {
            try out.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

enum Fmt {
    static func lap(_ t: Double?) -> String {
        guard let t, t.isFinite, t >= 0 else { return "-:--.---" }
        let m = Int(t) / 60
        let s = t - Double(m * 60)
        return String(format: "%d:%06.3f", m, s)
    }

    static func delta(_ d: Double?) -> String {
        guard let d else { return "±0.00" }
        return String(format: "%+.2f", d)
    }

    static func num(_ v: Double?, _ decimals: Int) -> String {
        guard let v, v.isFinite else { return "--" }
        return String(format: "%.\(decimals)f", v)
    }
}
