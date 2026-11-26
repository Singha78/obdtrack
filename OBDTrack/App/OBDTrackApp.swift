import SwiftUI
import UIKit

@main
struct OBDTrackApp: App {
    @StateObject private var obd = OBDManager()
    @StateObject private var location = LocationManager()
    @StateObject private var lap = LapTimer()
    @StateObject private var store = SessionStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(obd)
                .environmentObject(location)
                .environmentObject(lap)
                .environmentObject(store)
                .onAppear {
                    let lap = lap
                    let obd = obd
                    // Chaque point GPS alimente le chrono (avec les valeurs moteur du moment)
                    location.onUpdate = { loc in
                        MainActor.assumeIsolated { lap.process(loc, obd: obd) }
                    }
                }
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Moteur", systemImage: "gauge.with.dots.needle.67percent") }
            LapTimerView()
                .tabItem { Label("Chrono", systemImage: "stopwatch") }
            SessionsView()
                .tabItem { Label("Sessions", systemImage: "flag.checkered") }
            SettingsView()
                .tabItem { Label("Réglages", systemImage: "gearshape") }
        }
        .tint(.orange)
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true } // écran toujours allumé en piste
    }
}
