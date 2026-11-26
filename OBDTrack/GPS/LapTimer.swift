import Foundation
import CoreLocation
import UIKit

/// Chronométrage GPS : détection du passage de ligne, temps au tour, delta en direct.
@MainActor
final class LapTimer: ObservableObject {
    @Published private(set) var line: FinishLine?
    @Published private(set) var pendingLineCenter: CLLocationCoordinate2D?
    @Published private(set) var running = false
    @Published private(set) var lapStart: Date?
    @Published private(set) var laps: [Lap] = []
    @Published private(set) var delta: Double?
    @Published private(set) var trace: [CLLocationCoordinate2D] = []
    @Published private(set) var lastLapWasBest = false

    /// Un tour plus court que ça est ignoré (rebond sur la ligne).
    let minLapTime: Double = 15

    private struct ProfilePoint { let d: Double; let t: Double }

    private var samples: [Sample] = []
    private var engine: [EngineSample] = []
    private var sessionStart = Date()
    private var lastLoc: CLLocation?
    private var lapDistance = 0.0
    private var lapMaxSpeed = 0.0
    private var currentProfile: [ProfilePoint] = []
    private var bestProfile: [ProfilePoint] = []

    var bestLap: Lap? { laps.min { $0.time < $1.time } }
    var lastLap: Lap? { laps.last }
    var currentLapNumber: Int { laps.count + 1 }

    init() {
        if let data = UserDefaults.standard.data(forKey: "finishLine"),
           let l = try? JSONDecoder().decode(FinishLine.self, from: data) {
            line = l
        }
    }

    // MARK: Ligne de départ

    /// Si la voiture roule, la ligne est posée tout de suite dans le sens de roulage.
    /// À l'arrêt, elle sera posée ici dès que la voiture aura parcouru 15 m.
    func setLine(at loc: CLLocation) {
        if loc.course >= 0 && loc.speed > 3 {
            saveLine(FinishLine.make(at: loc.coordinate, heading: loc.course))
        } else {
            pendingLineCenter = loc.coordinate
        }
    }

    func clearLine() {
        pendingLineCenter = nil
        saveLine(nil)
    }

    private func saveLine(_ l: FinishLine?) {
        line = l
        pendingLineCenter = nil
        if let l, let d = try? JSONEncoder().encode(l) {
            UserDefaults.standard.set(d, forKey: "finishLine")
        } else {
            UserDefaults.standard.removeObject(forKey: "finishLine")
        }
    }

    // MARK: Session

    func startSession() {
        samples = []
        engine = []
        laps = []
        trace = []
        delta = nil
        lapStart = nil
        lapDistance = 0
        lapMaxSpeed = 0
        currentProfile = []
        bestProfile = []
        lastLapWasBest = false
        sessionStart = Date()
        running = true
    }

    func stopSession(track: String) -> Session? {
        running = false
        lapStart = nil
        delta = nil
        guard !samples.isEmpty else { return nil }
        return Session(id: UUID(), date: sessionStart, track: track, laps: laps, samples: samples,
                       line: line, engine: engine.isEmpty ? nil : engine)
    }

    func stopAndSave(track: String, store: SessionStore) -> String {
        guard let s = stopSession(track: track) else { return "Session vide, rien d'enregistré" }
        store.save(s)
        return "Session enregistrée · \(s.laps.count) tours"
    }

    /// Télémétrie moteur : appelé à chaque cycle de lecture OBD (bien plus souvent que le GPS).
    func recordEngine(_ values: [PID: Double]) {
        guard running, !values.isEmpty else { return }
        var v: [String: Double] = [:]
        for (p, x) in values { v[p.spec.key] = x }
        let gs = lastLoc.map { max(0, $0.speed) * 3.6 }
        engine.append(EngineSample(
            t: Date().timeIntervalSince(sessionStart),
            lap: lapStart == nil ? 0 : currentLapNumber,
            lat: lastLoc?.coordinate.latitude,
            lon: lastLoc?.coordinate.longitude,
            gs: gs,
            v: v
        ))
    }

    // MARK: Traitement de chaque point GPS

    func process(_ loc: CLLocation, obd: OBDManager?) {
        if let c = pendingLineCenter {
            let dist = CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: loc)
            if dist > 15 { saveLine(FinishLine.make(at: c, heading: bearing(from: c, to: loc.coordinate))) }
        }

        guard running else {
            lastLoc = loc
            return
        }
        defer { lastLoc = loc }

        let speedKmh = max(0, loc.speed) * 3.6
        trace.append(loc.coordinate)
        samples.append(Sample(
            t: loc.timestamp.timeIntervalSince(sessionStart),
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            gpsSpeed: speedKmh,
            rpm: obd?.values[.rpm],
            throttle: obd?.values[.throttle],
            obdSpeed: obd?.values[.speed],
            coolant: obd?.values[.coolant],
            lap: lapStart == nil ? 0 : currentLapNumber
        ))

        guard let prev = lastLoc else { return }

        if let start = lapStart {
            lapDistance += loc.distance(from: prev)
            let elapsed = loc.timestamp.timeIntervalSince(start)
            currentProfile.append(ProfilePoint(d: lapDistance, t: elapsed))
            lapMaxSpeed = max(lapMaxSpeed, speedKmh)
            if let ref = Self.interpolate(bestProfile, at: lapDistance) {
                delta = elapsed - ref
            }
        }

        guard let line, let crossTime = crossing(from: prev, to: loc, line: line) else { return }

        if let start = lapStart {
            let lapTime = crossTime.timeIntervalSince(start)
            guard lapTime > minLapTime else { return }
            let isBest = bestLap.map { lapTime < $0.time } ?? true
            laps.append(Lap(number: currentLapNumber, time: lapTime, maxSpeed: lapMaxSpeed,
                            startOffset: start.timeIntervalSince(sessionStart)))
            lastLapWasBest = isBest
            if isBest {
                bestProfile = currentProfile
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }
        lapStart = crossTime
        lapDistance = 0
        lapMaxSpeed = speedKmh
        currentProfile = []
        delta = nil
    }

    /// Instant précis du passage de ligne (interpolé entre deux points GPS), ou nil.
    private func crossing(from a: CLLocation, to b: CLLocation, line: FinishLine) -> Date? {
        let proj = Projector(origin: line.center)
        let p = proj.point(a.coordinate)
        let p2 = proj.point(b.coordinate)
        guard let u = segmentIntersection(p, p2, proj.point(line.a), proj.point(line.b)) else { return nil }
        let h = line.heading * .pi / 180
        let travel = SIMD2<Double>(sin(h), cos(h))
        guard ((p2 - p) * travel).sum() > 0 else { return nil } // mauvais sens
        let dt = b.timestamp.timeIntervalSince(a.timestamp)
        return a.timestamp.addingTimeInterval(dt * u)
    }

    /// Temps du meilleur tour à une distance donnée depuis la ligne.
    private static func interpolate(_ prof: [ProfilePoint], at d: Double) -> Double? {
        guard prof.count > 1, let first = prof.first, let last = prof.last, d <= last.d else { return nil }
        if d <= first.d { return first.t }
        var lo = 0
        var hi = prof.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if prof[mid].d < d { lo = mid } else { hi = mid }
        }
        let a = prof[lo], b = prof[hi]
        let span = b.d - a.d
        if span <= 0 { return a.t }
        return a.t + (b.t - a.t) * (d - a.d) / span
    }
}
