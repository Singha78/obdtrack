import Foundation
import CoreLocation
import Combine

/// GPS de l'iPhone, avec un mode démo qui simule des tours sur un circuit ovale.
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isDemo = false

    /// Appelé à chaque nouveau point GPS (file principale).
    var onUpdate: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()
    private var wantsUpdates = false
    private var demoTimer: Timer?
    private var theta = Double.pi / 2
    private var lapFactor = 1.0

    static let demoCenter = CLLocationCoordinate2D(latitude: 46.8640, longitude: 3.1645)

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
    }

    var accuracyText: String {
        if isDemo { return "GPS démo" }
        guard let l = location else { return "GPS en attente" }
        return String(format: "GPS ±%.0f m", l.horizontalAccuracy)
    }

    func start() {
        stopDemo()
        wantsUpdates = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        default:
            break
        }
    }

    func stop() {
        wantsUpdates = false
        manager.stopUpdatingLocation()
        stopDemo()
    }

    private func beginUpdates() {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    private func publish(_ l: CLLocation) {
        location = l
        onUpdate?(l)
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        authorization = m.authorizationStatus
        let ok = authorization == .authorizedWhenInUse || authorization == .authorizedAlways
        if ok && wantsUpdates && !isDemo { beginUpdates() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !isDemo else { return }
        for l in locations where l.horizontalAccuracy >= 0 && l.horizontalAccuracy < 50 {
            publish(l)
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    // MARK: Démo : ovale de 840 m x 320 m, 10 points par seconde

    func startDemo() {
        manager.stopUpdatingLocation()
        isDemo = true
        demoTimer?.invalidate()
        let dt = 0.1
        demoTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] _ in
            self?.demoStep(dt)
        }
    }

    func stopDemo() {
        demoTimer?.invalidate()
        demoTimer = nil
        isDemo = false
    }

    private func demoStep(_ dt: Double) {
        let a = 420.0, b = 160.0
        let s2 = sin(theta) * sin(theta)
        let c2 = cos(theta) * cos(theta)
        let v = (22 + 28 * s2) * lapFactor // m/s : lent dans les virages, rapide en ligne droite
        let dsdTheta = sqrt(a * a * s2 + b * b * c2)
        theta += v * dt / dsdTheta
        if theta >= 2 * .pi {
            theta -= 2 * .pi
            lapFactor = Double.random(in: 0.96...1.04)
        }
        let p = SIMD2(a * cos(theta), b * sin(theta))
        let dx = -a * sin(theta), dy = b * cos(theta)
        var course = atan2(dx, dy) * 180 / .pi
        if course < 0 { course += 360 }
        let c = Projector(origin: Self.demoCenter).coord(p)
        let l = CLLocation(coordinate: c, altitude: 200, horizontalAccuracy: 3, verticalAccuracy: 5,
                           course: course, speed: v, timestamp: Date())
        publish(l)
    }
}
