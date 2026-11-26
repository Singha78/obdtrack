import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var obd: OBDManager
    @AppStorage("redline") private var redline: Double = 6500
    @AppStorage("shiftRPM") private var shiftRPM: Double = 6200
    @AppStorage("maxRPM") private var maxRPM: Double = 8000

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
                    gauge.frame(height: geo.size.height * 0.44)
                    tiles(columns: 2)
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var gauge: some View {
        RPMGauge(rpm: obd.values[.rpm], speed: obd.values[.speed], maxRPM: maxRPM, redline: redline)
    }

    private func tiles(columns: Int) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(metrics) { MetricTile(metric: $0) }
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
                Text(String(format: "%.0f req/s", obd.refreshHz))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if obd.state != .connecting {
                Button("Connecter") { obd.connectWithSavedSettings() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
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

    private var metrics: [Metric] {
        let v = obd.values
        func show(_ p: PID) -> Bool { obd.supported.isEmpty || obd.supported.contains(p) }
        var m: [Metric] = []
        if show(.coolant) {
            m.append(Metric(id: "Eau", value: Fmt.num(v[.coolant], 0), unit: "°C",
                            color: tempColor(v[.coolant], cold: 70, hot: 105)))
        }
        if show(.oilTemp) {
            m.append(Metric(id: "Huile", value: Fmt.num(v[.oilTemp], 0), unit: "°C",
                            color: tempColor(v[.oilTemp], cold: 60, hot: 125)))
        }
        if show(.iat) {
            m.append(Metric(id: "Admission", value: Fmt.num(v[.iat], 0), unit: "°C",
                            color: tempColor(v[.iat], cold: -50, hot: 55)))
        }
        if show(.throttle) {
            m.append(Metric(id: "Papillon", value: Fmt.num(v[.throttle], 0), unit: "%",
                            color: .orange, progress: (v[.throttle] ?? 0) / 100))
        }
        if show(.load) {
            m.append(Metric(id: "Charge", value: Fmt.num(v[.load], 0), unit: "%",
                            color: .cyan, progress: (v[.load] ?? 0) / 100))
        }
        if show(.map) {
            let boost = v[.map].map { ($0 - (v[.baro] ?? 101.3)) / 100 }
            m.append(Metric(id: "Pression turbo", value: Fmt.num(boost, 2), unit: "bar",
                            color: (boost ?? 0) > 0.05 ? .orange : .white))
        }
        if show(.voltage) {
            let volt = v[.voltage]
            m.append(Metric(id: "Batterie", value: Fmt.num(volt, 1), unit: "V",
                            color: volt.map { $0 < 12.2 ? Color.red : Color.green } ?? .white))
        }
        if show(.lambda) {
            m.append(Metric(id: "Lambda", value: Fmt.num(v[.lambda], 2), unit: "λ"))
        }
        if show(.maf) {
            m.append(Metric(id: "Débit d'air", value: Fmt.num(v[.maf], 1), unit: "g/s"))
        }
        if show(.timing) {
            m.append(Metric(id: "Avance", value: Fmt.num(v[.timing], 1), unit: "°"))
        }
        if show(.stft) {
            m.append(Metric(id: "Correction CT", value: Fmt.num(v[.stft], 1), unit: "%"))
        }
        if show(.ltft) {
            m.append(Metric(id: "Correction LT", value: Fmt.num(v[.ltft], 1), unit: "%"))
        }
        if show(.fuelLevel) {
            m.append(Metric(id: "Carburant", value: Fmt.num(v[.fuelLevel], 0), unit: "%",
                            color: (v[.fuelLevel] ?? 100) < 15 ? .red : .white,
                            progress: (v[.fuelLevel] ?? 0) / 100))
        }
        return m
    }

    private func tempColor(_ v: Double?, cold: Double, hot: Double) -> Color {
        guard let v else { return .white }
        if v >= hot { return .red }
        if v < cold { return .cyan }
        return .green
    }
}
