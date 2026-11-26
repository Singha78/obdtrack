import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var obd: OBDManager
    @AppStorage("redline") private var redline: Double = 6500
    @AppStorage("shiftRPM") private var shiftRPM: Double = 6200
    @AppStorage("maxRPM") private var maxRPM: Double = 8000
    @AppStorage("dashTiles") private var dashTiles = TileCatalog.defaultDash
    @State private var showPicker = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            VStack(spacing: 10) {
                header
                ShiftLights(rpm: obd.values[.rpm] ?? 0, shiftRPM: shiftRPM)
                    .frame(height: 16)
                if landscape {
                    HStack(spacing: 14) {
                        gauge
                        tiles(columns: 3)
                    }
                } else {
                    gauge.frame(height: geo.size.height * 0.42)
                    tiles(columns: 2)
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $showPicker) {
            TilePickerView(keyList: $dashTiles, supported: obd.supported, title: "Valeurs du dashboard")
        }
    }

    private var gauge: some View {
        RPMGauge(rpm: obd.values[.rpm], speed: obd.values[.speed], maxRPM: maxRPM, redline: redline)
    }

    private func tiles(columns: Int) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(TileCatalog.metrics(keyList: dashTiles, values: obd.values, supported: obd.supported)) {
                    MetricTile(metric: $0)
                }
                AddTile { showPicker = true }
            }
            .padding(.bottom, 10)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(stateColor).frame(width: 10, height: 10)
            Text(obd.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if obd.state == .connected {
                Text(String(format: "%.0f Hz", obd.refreshHz))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if obd.state != .connecting {
                Button("Connecter") { obd.connectWithSavedSettings() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            Button {
                showPicker = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Choisir les valeurs affichées")
        }
    }

    private var stateColor: Color {
        switch obd.state {
        case .connected: return .green
        case .connecting: return .yellow
        case .disconnected: return .gray
        case .failed: return .red
        }
    }
}
