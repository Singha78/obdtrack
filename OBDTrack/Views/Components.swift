import SwiftUI

/// Arc de compte-tours : 0 = en bas à gauche, 1 = en bas à droite (270°).
struct ArcShape: Shape {
    var from: Double
    var to: Double
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) / 2 - inset
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.addArc(center: c, radius: max(r, 1),
                 startAngle: .degrees(135 + 270 * from),
                 endAngle: .degrees(135 + 270 * max(from, to)),
                 clockwise: false)
        return p
    }
}

struct RPMGauge: View {
    let rpm: Double?
    let speed: Double?
    let maxRPM: Double
    let redline: Double

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let lw = size * 0.075
            let frac = min(max((rpm ?? 0) / maxRPM, 0), 1)
            let redFrac = min(max(redline / maxRPM, 0), 1)
            let inRed = (rpm ?? 0) >= redline

            ZStack {
                ArcShape(from: 0, to: 1, inset: lw / 2)
                    .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                ArcShape(from: redFrac, to: 1, inset: lw / 2)
                    .stroke(Color.red.opacity(0.35), style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                ArcShape(from: 0, to: frac, inset: lw / 2)
                    .stroke(
                        AngularGradient(colors: [.green, .yellow, .orange, .red], center: .center,
                                        startAngle: .degrees(135), endAngle: .degrees(405)),
                        style: StrokeStyle(lineWidth: lw, lineCap: .round))
                    .shadow(color: inRed ? Color.red : Color.orange.opacity(0.6), radius: inRed ? 14 : 6)
                    .animation(.linear(duration: 0.08), value: frac)

                ZStack {
                    ForEach(0...Int(maxRPM / 1000), id: \.self) { k in
                        let ang = (135 + 270 * Double(k) * 1000 / maxRPM) * .pi / 180
                        let rr = size / 2 - lw * 2.0
                        Text("\(k)")
                            .font(.system(size: size * 0.055, weight: .semibold, design: .rounded))
                            .foregroundStyle(Double(k) * 1000 >= redline ? Color.red : Color.white.opacity(0.7))
                            .position(x: size / 2 + rr * cos(ang), y: size / 2 + rr * sin(ang))
                    }
                }
                .frame(width: size, height: size)

                VStack(spacing: 0) {
                    Text(rpm.map { String(Int($0)) } ?? "----")
                        .font(.system(size: size * 0.19, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(inRed ? Color.red : Color.white)
                    Text("tr/min")
                        .font(.system(size: size * 0.05))
                        .foregroundStyle(.secondary)
                    Text(speed.map { String(Int($0)) } ?? "--")
                        .font(.system(size: size * 0.13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .padding(.top, size * 0.03)
                    Text("km/h")
                        .font(.system(size: size * 0.045))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

/// Rampe de LED de passage de rapport.
struct ShiftLights: View {
    let rpm: Double
    let shiftRPM: Double
    private let count = 10

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let shift = rpm >= shiftRPM
            let blink = Int(ctx.date.timeIntervalSinceReferenceDate * 10) % 2 == 0
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { i in
                    let threshold = shiftRPM - 2000 + Double(i) * 2000 / Double(count)
                    let lit = rpm >= threshold
                    Capsule()
                        .fill(shift ? (blink ? Color.blue : Color.clear) : (lit ? color(i) : Color.white.opacity(0.08)))
                        .shadow(color: lit ? color(i) : .clear, radius: 4)
                }
            }
        }
    }

    private func color(_ i: Int) -> Color {
        if i < 4 { return .green }
        if i < 7 { return .yellow }
        return .red
    }
}

struct Metric: Identifiable {
    let key: String
    let title: String
    let value: String
    let unit: String
    var color: Color = .white
    var progress: Double?
    var id: String { key }
}

struct MetricTile: View {
    let metric: Metric
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(metric.title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(metric.value)
                    .font(.system(size: compact ? 34 : 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(metric.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(metric.unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let p = metric.progress {
                ProgressView(value: min(max(p, 0), 1))
                    .tint(metric.color)
            }
        }
        .padding(compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(metric.color.opacity(0.25), lineWidth: 1))
    }
}

/// Tuile "+" pour ajouter des valeurs.
struct AddTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "plus.circle.fill").font(.title2)
                Text("Ajouter").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.orange.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
        }
        .buttonStyle(.plain)
    }
}

/// Barre de régime horizontale (écran Piste).
struct RPMBar: View {
    let rpm: Double
    let maxRPM: Double
    let redline: Double

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let f = min(max(rpm / maxRPM, 0), 1)
            let rf = min(max(redline / maxRPM, 0), 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.08))
                Rectangle().fill(Color.red.opacity(0.3))
                    .frame(width: w * (1 - rf))
                    .offset(x: w * rf)
                LinearGradient(colors: [.green, .yellow, .orange, .red], startPoint: .leading, endPoint: .trailing)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: w * f)
                    }
                    .animation(.linear(duration: 0.08), value: f)
            }
            .clipShape(Capsule())
        }
    }
}

struct StatBox: View {
    let title: String
    let value: String
    var color: Color = .white

    var body: some View {
        VStack(spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
    }
}
