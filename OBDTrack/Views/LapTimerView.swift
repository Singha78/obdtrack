import SwiftUI
import MapKit

struct LapTimerView: View {
    @EnvironmentObject var lap: LapTimer
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var store: SessionStore
    @AppStorage("trackName") private var trackName = "Circuit"
    @AppStorage("gpsDemo") private var gpsDemo = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var confirmStop = false
    @State private var banner: String?

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            Group {
                if landscape {
                    HStack(spacing: 12) {
                        timerPanel.frame(width: geo.size.width * 0.5)
                        mapPanel
                    }
                } else {
                    VStack(spacing: 12) {
                        timerPanel
                        mapPanel.frame(minHeight: geo.size.height * 0.28)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { startGPS() }
        .onChange(of: gpsDemo) { startGPS() }
        .onChange(of: lap.line) {
            if let l = lap.line {
                camera = .region(MKCoordinateRegion(center: l.center, latitudinalMeters: 1500, longitudinalMeters: 1500))
            }
        }
        .confirmationDialog("Terminer la session ?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Terminer et enregistrer") { finish() }
            Button("Continuer", role: .cancel) {}
        }
    }

    private func startGPS() {
        if gpsDemo { location.startDemo() } else { location.start() }
    }

    private func finish() {
        if let s = lap.stopSession(track: trackName) {
            store.save(s)
            banner = "Session enregistrée · \(s.laps.count) tours"
        } else {
            banner = "Session vide, rien d'enregistré"
        }
    }

    // MARK: Chrono

    private var timerPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Label(location.accuracyText, systemImage: "location.fill")
                    .font(.caption)
                    .foregroundStyle(gpsColor)
                Spacer()
                Text(lap.running ? "TOUR \(lap.currentLapNumber)" : trackName.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }

            TimelineView(.animation(minimumInterval: 0.05)) { ctx in
                Text(Fmt.lap(lap.lapStart.map { ctx.date.timeIntervalSince($0) }))
                    .font(.system(size: 64, weight: .heavy, design: .monospaced))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .foregroundStyle(lap.lapStart == nil ? Color.secondary : Color.white)
            }

            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Text(Fmt.delta(lap.delta))
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .foregroundStyle(deltaColor)

            HStack(spacing: 8) {
                StatBox(title: "Dernier", value: Fmt.lap(lap.lastLap?.time),
                        color: lap.lastLapWasBest ? .purple : .white)
                StatBox(title: "Meilleur", value: Fmt.lap(lap.bestLap?.time), color: .purple)
                StatBox(title: "Tours", value: "\(lap.laps.count)")
            }

            HStack(spacing: 10) {
                Button {
                    if lap.running { confirmStop = true } else { banner = nil; lap.startSession() }
                } label: {
                    Label(lap.running ? "Stop" : "Départ", systemImage: lap.running ? "stop.fill" : "flag.checkered")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(lap.running ? .red : .green)

                Button {
                    if let l = location.location { lap.setLine(at: l) }
                } label: {
                    Label("Ligne ici", systemImage: "mappin.and.ellipse")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(location.location == nil)
            }
            .controlSize(.large)

            if let banner {
                Text(banner).font(.footnote).foregroundStyle(.green)
            }

            lapList
        }
    }

    private var lapList: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(Array(lap.laps.reversed())) { l in
                    let best = l.id == lap.bestLap?.id
                    HStack {
                        Text("T\(l.number)").foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                        Text(Fmt.lap(l.time)).foregroundStyle(best ? Color.purple : Color.white)
                        Spacer()
                        if let b = lap.bestLap, !best {
                            Text(String(format: "+%.2f", l.time - b.time)).foregroundStyle(.red)
                        }
                        Text("\(Int(l.maxSpeed)) km/h").foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    }
                    .font(.system(.body, design: .monospaced))
                }
            }
        }
    }

    // MARK: Carte

    private var mapPanel: some View {
        Map(position: $camera) {
            if lap.trace.count > 1 {
                MapPolyline(coordinates: lap.trace)
                    .stroke(.orange, lineWidth: 3)
            }
            if let l = lap.line {
                MapPolyline(coordinates: [l.a, l.b])
                    .stroke(.red, lineWidth: 6)
            }
            if let c = lap.pendingLineCenter {
                Annotation("Ligne", coordinate: c) {
                    Image(systemName: "flag.checkered").foregroundStyle(.white).padding(6)
                        .background(Circle().fill(.red))
                }
            }
            if let me = location.location {
                Annotation("", coordinate: me.coordinate) {
                    Circle().fill(.blue).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
        .mapStyle(.hybrid)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Aides

    private var hint: String {
        if lap.line == nil && lap.pendingLineCenter == nil {
            return "Place la ligne : appuie sur « Ligne ici » en passant sur la ligne de départ."
        }
        if lap.pendingLineCenter != nil { return "Roule 15 m pour orienter la ligne…" }
        if !lap.running { return "Appuie sur Départ, le chrono démarre au passage de la ligne." }
        if lap.lapStart == nil { return "Passe la ligne pour lancer le tour 1" }
        return " "
    }

    private var deltaColor: Color {
        guard let d = lap.delta else { return .secondary }
        return d <= 0 ? .green : .red
    }

    private var gpsColor: Color {
        if location.isDemo { return .cyan }
        guard let a = location.location?.horizontalAccuracy else { return .red }
        return a <= 8 ? .green : (a <= 20 ? .yellow : .red)
    }
}
