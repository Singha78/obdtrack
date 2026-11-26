import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var lap: LapTimer
    @AppStorage("connKind") private var kind: ConnectionKind = .demo
    @AppStorage("wifiHost") private var host = "192.168.0.10"
    @AppStorage("wifiPort") private var port = 35000
    @AppStorage("bleDeviceID") private var bleID = ""
    @AppStorage("redline") private var redline: Double = 6500
    @AppStorage("shiftRPM") private var shiftRPM: Double = 6200
    @AppStorage("maxRPM") private var maxRPM: Double = 8000
    @AppStorage("gpsDemo") private var gpsDemo = false
    @AppStorage("trackName") private var trackName = "Circuit"
    @State private var scanning = false
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                adapterSection
                dtcSection
                Section("Compte-tours") {
                    Stepper("Zone rouge : \(Int(redline)) tr/min", value: $redline, in: 3000...12000, step: 100)
                    Stepper("Shift light : \(Int(shiftRPM)) tr/min", value: $shiftRPM, in: 2500...12000, step: 100)
                    Stepper("Échelle max : \(Int(maxRPM)) tr/min", value: $maxRPM, in: 5000...12000, step: 1000)
                }
                Section {
                    TextField("Nom du circuit", text: $trackName)
                    Toggle("GPS démo (circuit simulé)", isOn: $gpsDemo)
                    Button("Effacer la ligne de départ", role: .destructive) { lap.clearLine() }
                        .disabled(lap.line == nil)
                } header: {
                    Text("Chrono GPS")
                } footer: {
                    Text("La ligne de départ est gardée en mémoire. Efface-la en changeant de circuit.")
                }
                if !obd.elmVersion.isEmpty {
                    Section("Adaptateur") {
                        LabeledContent("Version", value: obd.elmVersion)
                        LabeledContent("Protocole", value: obd.protocolName)
                        LabeledContent("Mode de lecture", value: obd.speedMode)
                        LabeledContent("Rafraîchissement", value: String(format: "%.0f Hz", obd.refreshHz))
                        LabeledContent("Capteurs détectés", value: "\(obd.supported.count)")
                    }
                }
            }
            .navigationTitle("Réglages")
            .onDisappear {
                obd.stopScan()
                scanning = false
            }
            .confirmationDialog("Effacer les codes défaut ?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Effacer", role: .destructive) { Task { await obd.clearDTCs() } }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Moteur arrêté, contact mis. Le voyant s'éteint et les tests de diagnostic (readiness) repartent de zéro. Le défaut revient s'il est toujours présent.")
            }
        }
    }

    private var adapterSection: some View {
        Section {
            Picker("Type", selection: $kind) {
                ForEach(ConnectionKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            switch kind {
            case .wifi:
                TextField("Adresse IP", text: $host)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                TextField("Port", value: $port, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
            case .ble:
                Button(scanning ? "Arrêter la recherche" : "Rechercher les adaptateurs") {
                    scanning.toggle()
                    if scanning { obd.startScan() } else { obd.stopScan() }
                }
                ForEach(obd.devices) { d in
                    Button {
                        bleID = d.id.uuidString
                    } label: {
                        HStack {
                            Text(d.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(d.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                            if bleID == d.id.uuidString {
                                Image(systemName: "checkmark").foregroundStyle(.orange)
                            }
                        }
                    }
                }
            case .demo:
                Text("Données moteur simulées pour tester l'app sans voiture.")
                    .foregroundStyle(.secondary)
            }

            Text(obd.status).font(.footnote).foregroundStyle(.secondary)

            Button(obd.isActive ? "Déconnecter" : "Connecter") {
                if obd.isActive {
                    obd.disconnect()
                } else {
                    scanning = false
                    obd.stopScan()
                    obd.connect(kind: kind, host: host, port: port, deviceID: UUID(uuidString: bleID))
                }
            }
            .bold()
        } header: {
            Text("Adaptateur OBD2")
        } footer: {
            Text("iPhone : adaptateur ELM327 Bluetooth LE (4.0) ou WiFi. Les modèles Bluetooth « classique » ne fonctionnent pas sur iOS. En WiFi, connecte d'abord l'iPhone au réseau de l'adaptateur.")
        }
    }

    private var dtcSection: some View {
        Section("Codes défaut moteur") {
            Button {
                Task { await obd.readDTCs() }
            } label: {
                HStack {
                    Text("Lire les codes défaut")
                    if obd.isReadingDTC {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(obd.state != .connected)

            if let codes = obd.dtcs {
                if codes.isEmpty {
                    Label("Aucun défaut enregistré", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    ForEach(codes, id: \.self) { c in
                        Label(c, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.system(.body, design: .monospaced))
                    }
                    Button("Effacer les codes défaut", role: .destructive) { confirmClear = true }
                }
            }
        }
    }
}
