import SwiftUI

/// Écran Piste : temps au tour + valeurs moteur importantes sur un seul écran.
struct RaceView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var lap: LapTimer
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var store: SessionStore
    @AppStorage("raceTiles") private var raceTiles = TileCatalog.defaultRace
    @AppStorage("redline") private var redline: Double = 6500
    @AppStorage("shiftRPM") private var shiftRPM: Double = 6200
    @AppStorage("maxRPM") private var maxRPM: Double = 8000
    @AppStorage("trackName") private var trackName = "Circuit"
    @AppStorage("gpsDemo") private var gpsDemo = false
    @State private var showPicker = false
    @State private var confirmStop = false
    @State private var banner: String?

    private var rpm: Double { obd.values[.rpm] ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            VStack(spacing: 8) {
                topBar
                ShiftLights(rpm: rpm, shiftRPM: shiftRPM)
                    .frame(height: 14)
                if landscape {
                    HStack(alignment: .top, spacing: 14) {
                        lapPanel(size: min(90, geo.size.height * 0.26))
                            .frame(width: geo.size.width * 0.48)
                        VStack(spacing: 8) {
                            enginePanel(size: 44)
                            tilesGrid(columns: 2)
                        }
                    }
                } else {
                    enginePanel(size: 54)
                    lapPanel(size: 68)
                    tilesGrid(columns: 2)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            if gpsDemo { location.startDemo() } else { location.start() }
        }
        .sheet(isPresented: $showPicker) {
            TilePickerView(keyList: $raceTiles, supported: obd.supported, title: "Valeurs de l'écran Piste")
        }
        .confirmationDialog("Terminer la session ?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Terminer et enregistrer") { banner = lap.stopAndSave(track: trackName, store: store) }
            Button("Continuer", role: .cancel) {}
        }
    }

    // MARK: Barre du haut

    private var topBar: some View {
        HStack(spacing: 10) {
            Circle().fill(obd.state == .connected ? Color.green : Color.red).frame(width: 9, height: 9)
            Text(obd.state == .connected ? String(format: "OBD %.0f Hz", obd.refreshHz) : "OBD déconnecté")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(location.accuracyText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                if lap.running { confirmStop = true } else { banner = nil; lap.startSession() }
            } label: {
                Label(lap.running ? "Stop" : "Départ", systemImage: lap.running ? "stop.fill" : "flag.checkered")
                    .font(.caption.weight(.bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(lap.running ? .red : .green)
            .controlSize(.small)
            Button {
                showPicker = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
        }
    }

    // MARK: Chrono

    private func lapPanel(size: CGFloat) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(lap.running ? "TOUR \(lap.currentLapNumber)" : trackName.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if lap.line == nil {
                    Text("Place la ligne dans l'onglet Chrono")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            TimelineView(.animation(minimumInterval: 0.05)) { ctx in
                Text(Fmt.lap(lap.lapStart.map { ctx.date.timeIntervalSince($0) }))
                    .font(.system(size: size, weight: .heavy, design: .monospaced))
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .foregroundStyle(lap.lapStart == nil ? Color.secondary : Color.white)
            }
            Text(Fmt.delta(lap.delta))
                .font(.system(size: size * 0.6, weight: .bold, design: .monospaced))
                .foregroundStyle(deltaColor)
            HStack(spacing: 8) {
                StatBox(title: "Dernier", value: Fmt.lap(lap.lastLap?.time),
                        color: lap.lastLapWasBest ? .purple : .white)
                StatBox(title: "Meilleur", value: Fmt.lap(lap.bestLap?.time), color: .purple)
            }
            if let banner {
                Text(banner).font(.footnote).foregroundStyle(.green)
            }
        }
    }

    private var deltaColor: Color {
        guard let d = lap.delta else { return .secondary }
        return d <= 0 ? .green : .red
    }

    // MARK: Moteur

    private func enginePanel(size: CGFloat) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(rpm > 0 ? "\(Int(rpm))" : "----")
                    .font(.system(size: size, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(rpm >= redline ? Color.red : Color.white)
                Text("tr/min").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.num(obd.values[.speed], 0))
                    .font(.system(size: size, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                Text("km/h").font(.caption).foregroundStyle(.secondary)
            }
            RPMBar(rpm: rpm, maxRPM: maxRPM, redline: redline)
                .frame(height: 16)
        }
    }

    private func tilesGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(TileCatalog.metrics(keyList: raceTiles, values: obd.values, supported: obd.supported)) {
                MetricTile(metric: $0, compact: true)
            }
        }
    }
}
