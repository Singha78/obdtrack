import SwiftUI

/// Catalogue des tuiles affichables : tous les PIDs + valeurs calculées ("boost").
enum TileCatalog {
    static let defaultDash = "coolant,oil_temp,iat,throttle,pedal,pedal_d,load,boost,voltage,lambda_cmd,stft,ltft,timing"
    static let defaultRace = "coolant,oil_temp,pedal,pedal_d,throttle,iat"

    static var allKeys: [String] {
        var k = PID.allCases.map { $0.spec.key }
        if let i = k.firstIndex(of: "map") { k.insert("boost", at: i + 1) } else { k.append("boost") }
        return k
    }

    static func keys(from s: String) -> [String] {
        s.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    static func name(_ k: String) -> String {
        if k == "boost" { return "Pression turbo (bar)" }
        guard let p = PID(key: k) else { return k }
        return "\(p.spec.name) (\(p.spec.unit))"
    }

    static func isSupported(_ k: String, _ sup: Set<PID>) -> Bool {
        if sup.isEmpty { return true } // pas encore connecté : on affiche tout
        if k == "boost" { return sup.contains(.map) }
        guard let p = PID(key: k) else { return false }
        return sup.contains(p)
    }

    /// PIDs à lire pour alimenter les tuiles du Dashboard et de l'écran Piste.
    static func wantedPIDs() -> Set<PID> {
        let d = UserDefaults.standard
        let list = keys(from: d.string(forKey: "dashTiles") ?? defaultDash)
            + keys(from: d.string(forKey: "raceTiles") ?? defaultRace)
        var s = Set<PID>()
        for k in list {
            if k == "boost" {
                s.insert(.map)
                s.insert(.baro)
            } else if let p = PID(key: k) {
                s.insert(p)
            }
        }
        return s
    }

    static func metrics(keyList: String, values: [PID: Double], supported: Set<PID>) -> [Metric] {
        keys(from: keyList)
            .filter { isSupported($0, supported) }
            .compactMap { metric($0, values) }
    }

    static func metric(_ k: String, _ v: [PID: Double]) -> Metric? {
        if k == "boost" {
            let b = v[.map].map { ($0 - (v[.baro] ?? 101.3)) / 100 }
            return Metric(key: k, title: "Turbo", value: Fmt.num(b, 2), unit: "bar",
                          color: (b ?? 0) > 0.05 ? Color.orange : Color.white)
        }
        guard let p = PID(key: k) else { return nil }
        let s = p.spec
        let x = v[p]
        var color = Color.white
        var progress: Double?
        switch p {
        case .coolant: color = tempColor(x, cold: 70, hot: 105)
        case .oilTemp: color = tempColor(x, cold: 60, hot: 125)
        case .iat: color = tempColor(x, cold: -50, hot: 55)
        case .catTemp: color = tempColor(x, cold: 250, hot: 900)
        case .voltage:
            if let x { color = x < 12.2 ? Color.red : Color.green }
        case .fuelLevel:
            color = (x ?? 100) < 15 ? Color.red : Color.white
            progress = (x ?? 0) / 100
        case .throttle, .relThrottle, .throttleB, .throttleCmd:
            color = .orange
            progress = (x ?? 0) / 100
        case .pedal, .pedalD, .pedalE:
            color = .green
            progress = (x ?? 0) / 100
        case .load, .absLoad:
            color = .cyan
            progress = min(1, (x ?? 0) / 100)
        default:
            break
        }
        return Metric(key: k, title: s.short, value: Fmt.num(x, s.decimals), unit: s.unit,
                      color: color, progress: progress)
    }

    static func tempColor(_ v: Double?, cold: Double, hot: Double) -> Color {
        guard let v else { return .white }
        if v >= hot { return .red }
        if v < cold { return .cyan }
        return .green
    }
}

/// Feuille de choix des valeurs affichées (ajout, retrait, ordre).
struct TilePickerView: View {
    @Binding var keyList: String
    let supported: Set<PID>
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String] = []

    private var available: [String] {
        TileCatalog.allKeys.filter { !selected.contains($0) && TileCatalog.isSupported($0, supported) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if selected.isEmpty {
                        Text("Aucune valeur affichée").foregroundStyle(.secondary)
                    }
                    ForEach(selected, id: \.self) { k in
                        Text(TileCatalog.name(k))
                    }
                    .onMove { selected.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { selected.remove(atOffsets: $0) }
                } header: {
                    Text("Affichées")
                } footer: {
                    Text("Glisse vers la gauche pour retirer. « Modifier » pour changer l'ordre.")
                }
                Section {
                    ForEach(available, id: \.self) { k in
                        Button {
                            selected.append(k)
                        } label: {
                            Label(TileCatalog.name(k), systemImage: "plus.circle.fill")
                        }
                    }
                } header: {
                    Text(supported.isEmpty ? "Toutes les valeurs OBD" : "Disponibles sur ta voiture")
                } footer: {
                    Text("Moins il y a de valeurs, plus la lecture est rapide.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") {
                        keyList = selected.joined(separator: ",")
                        dismiss()
                    }
                }
            }
            .onAppear { selected = TileCatalog.keys(from: keyList) }
        }
    }
}
