import SwiftUI
import MapKit
import Charts

struct SessionsView: View {
    @EnvironmentObject var store: SessionStore

    var body: some View {
        NavigationStack {
            List {
                if store.sessions.isEmpty {
                    ContentUnavailableView("Aucune session", systemImage: "flag.checkered",
                                           description: Text("Lance une session dans l'onglet Chrono."))
                }
                ForEach(store.sessions) { s in
                    NavigationLink {
                        SessionDetailView(session: s)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.track).font(.headline)
                            Text(s.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Label("\(s.laps.count) tours", systemImage: "arrow.triangle.2.circlepath")
                                Spacer()
                                Label(Fmt.lap(s.bestLap?.time), systemImage: "trophy.fill")
                                    .foregroundStyle(.purple)
                            }
                            .font(.subheadline.monospacedDigit())
                        }
                    }
                }
                .onDelete { store.delete(at: $0) }
            }
            .navigationTitle("Sessions")
        }
    }
}

struct SessionDetailView: View {
    @EnvironmentObject var store: SessionStore
    let session: Session
    @State private var csvURL: URL?
    @State private var channels: [String] = []
    @State private var channel = "rpm"

    private struct ChartPoint: Identifiable {
        let id: Int
        let t: Double
        let v: Double
        let name: String
    }

    private struct Segment: Identifiable {
        let id: Int
        let coords: [CLLocationCoordinate2D]
        let color: Color
    }

    /// Trace découpée en tronçons colorés selon la vitesse (rouge = lent, vert = rapide).
    private var segments: [Segment] {
        let s = session.samples
        guard s.count > 1 else { return [] }
        let speeds = s.map(\.gpsSpeed)
        let lo = speeds.min() ?? 0
        let hi = max((speeds.max() ?? 1), lo + 1)
        var out: [Segment] = []
        let step = 5
        var i = 0
        while i < s.count - 1 {
            let end = min(i + step, s.count - 1)
            let chunk = s[i...end]
            let avg = chunk.map(\.gpsSpeed).reduce(0, +) / Double(chunk.count)
            let f = (avg - lo) / (hi - lo)
            out.append(Segment(id: i,
                               coords: chunk.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) },
                               color: Color(hue: 0.33 * f, saturation: 0.9, brightness: 1)))
            i = end
        }
        return out
    }

    /// Points pour le graphique (500 max).
    private var chartSamples: [Sample] {
        let s = session.samples
        let step = max(1, s.count / 500)
        return stride(from: 0, to: s.count, by: step).map { s[$0] }
    }

    /// Valeur d'un ancien point GPS (sessions enregistrées avant la télémétrie complète).
    private func legacy(_ s: Sample, _ key: String) -> Double? {
        switch key {
        case "rpm": return s.rpm
        case "throttle": return s.throttle
        case "speed": return s.obdSpeed
        case "coolant": return s.coolant
        default: return nil
        }
    }

    /// Série temporelle d'un canal, réduite à 800 points max.
    private func series(_ key: String, name: String) -> [(t: Double, v: Double, name: String)] {
        var pts: [(t: Double, v: Double, name: String)] = []
        if let e = session.engine, !e.isEmpty {
            pts = e.compactMap { x in x.v[key].map { (t: x.t, v: $0, name: name) } }
        } else {
            pts = session.samples.compactMap { x in legacy(x, key).map { (t: x.t, v: $0, name: name) } }
        }
        let step = max(1, pts.count / 800)
        return stride(from: 0, to: pts.count, by: step).map { pts[$0] }
    }

    private func points(_ list: [(t: Double, v: Double, name: String)]) -> [ChartPoint] {
        list.enumerated().map { ChartPoint(id: $0.offset, t: $0.element.t, v: $0.element.v, name: $0.element.name) }
    }

    private var pedalKey: String? {
        if channels.contains("pedal") { return "pedal" }
        if channels.contains("pedal_d") { return "pedal_d" }
        return nil
    }

    private func findChannels() -> [String] {
        var present = Set<String>()
        if let e = session.engine, !e.isEmpty {
            for x in e { present.formUnion(x.v.keys) }
        } else {
            for k in ["rpm", "throttle", "speed", "coolant"] where session.samples.contains(where: { legacy($0, k) != nil }) {
                present.insert(k)
            }
        }
        return PID.allCases.map { $0.spec.key }.filter { present.contains($0) }
    }

    var body: some View {
        List {
            Section {
                Map {
                    ForEach(segments) { seg in
                        MapPolyline(coordinates: seg.coords).stroke(seg.color, lineWidth: 4)
                    }
                    if let l = session.line {
                        MapPolyline(coordinates: [l.a, l.b]).stroke(.white, lineWidth: 6)
                    }
                }
                .mapStyle(.hybrid)
                .frame(height: 280)
                .listRowInsets(EdgeInsets())
            }

            Section("Résumé") {
                row("Meilleur tour", Fmt.lap(session.bestLap?.time))
                row("Tours", "\(session.laps.count)")
                row("Vitesse max GPS", "\(Int(session.maxSpeed)) km/h")
                row("Durée", Fmt.lap(session.duration))
            }

            if !session.laps.isEmpty {
                Section("Tours") {
                    ForEach(session.laps) { l in
                        let best = l.id == session.bestLap?.id
                        HStack {
                            Text("T\(l.number)").foregroundStyle(.secondary)
                            Text(Fmt.lap(l.time)).foregroundStyle(best ? Color.purple : Color.primary)
                            Spacer()
                            if let b = session.bestLap, !best {
                                Text(String(format: "+%.2f", l.time - b.time)).foregroundStyle(.red)
                            }
                            Text("\(Int(l.maxSpeed)) km/h").foregroundStyle(.secondary)
                        }
                        .font(.system(.body, design: .monospaced))
                    }
                }
            }

            Section("Vitesse (km/h)") {
                Chart(chartSamples, id: \.t) { x in
                    LineMark(x: .value("Temps (s)", x.t), y: .value("km/h", x.gpsSpeed))
                        .foregroundStyle(.orange)
                }
                .frame(height: 180)
            }

            if channels.contains("throttle") || pedalKey != nil {
                Section("Pédale et papillon (%)") {
                    Chart(points(series(pedalKey ?? "", name: "Pédale") + series("throttle", name: "Papillon"))) { p in
                        LineMark(x: .value("Temps (s)", p.t), y: .value("%", p.v), series: .value("Canal", p.name))
                            .foregroundStyle(by: .value("Canal", p.name))
                    }
                    .chartForegroundStyleScale(["Pédale": Color.green, "Papillon": Color.orange])
                    .chartYScale(domain: 0...100)
                    .frame(height: 180)
                }
            }

            if !channels.isEmpty {
                Section("Télémétrie") {
                    Picker("Canal", selection: $channel) {
                        ForEach(channels, id: \.self) { k in
                            Text(PID(key: k)?.spec.name ?? k).tag(k)
                        }
                    }
                    Chart(points(series(channel, name: channel))) { p in
                        LineMark(x: .value("Temps (s)", p.t), y: .value("Valeur", p.v))
                            .foregroundStyle(.red)
                    }
                    .frame(height: 200)
                }
            }

            Section {
                if let csvURL {
                    ShareLink(item: csvURL) {
                        Label("Exporter les données (CSV)", systemImage: "square.and.arrow.up")
                    }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle(session.track)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            channels = findChannels()
            if !channels.contains(channel), let first = channels.first { channel = first }
            csvURL = store.exportCSV(session)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
