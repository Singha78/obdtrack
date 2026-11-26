import Foundation
import CoreLocation

/// Projection locale en mètres (x = est, y = nord) autour d'un point d'origine.
/// Largement assez précis à l'échelle d'un circuit.
struct Projector {
    let lat0: Double
    let lon0: Double
    let kx: Double
    let ky: Double

    init(origin: CLLocationCoordinate2D) {
        lat0 = origin.latitude
        lon0 = origin.longitude
        ky = 111_132.0
        kx = 111_320.0 * cos(lat0 * .pi / 180)
    }

    func point(_ c: CLLocationCoordinate2D) -> SIMD2<Double> {
        SIMD2((c.longitude - lon0) * kx, (c.latitude - lat0) * ky)
    }

    func coord(_ p: SIMD2<Double>) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat0 + p.y / ky, longitude: lon0 + p.x / kx)
    }
}

/// Intersection des segments [p, p2] et [q, q2].
/// Renvoie la fraction t (0…1) le long de [p, p2], ou nil s'ils ne se croisent pas.
func segmentIntersection(_ p: SIMD2<Double>, _ p2: SIMD2<Double>,
                         _ q: SIMD2<Double>, _ q2: SIMD2<Double>) -> Double? {
    let r = p2 - p
    let s = q2 - q
    let denom = r.x * s.y - r.y * s.x
    if abs(denom) < 1e-9 { return nil }
    let qp = q - p
    let t = (qp.x * s.y - qp.y * s.x) / denom
    let u = (qp.x * r.y - qp.y * r.x) / denom
    return (t >= 0 && t <= 1 && u >= 0 && u <= 1) ? t : nil
}

/// Ligne de départ/arrivée : segment perpendiculaire au sens de roulage.
struct FinishLine: Codable, Equatable {
    var aLat: Double
    var aLon: Double
    var bLat: Double
    var bLon: Double
    /// Cap de roulage en degrés (0 = nord). Seuls les passages dans ce sens comptent.
    var heading: Double

    var a: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: aLat, longitude: aLon) }
    var b: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: bLat, longitude: bLon) }
    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: (aLat + bLat) / 2, longitude: (aLon + bLon) / 2)
    }

    static func make(at c: CLLocationCoordinate2D, heading: Double, halfWidth: Double = 15) -> FinishLine {
        let proj = Projector(origin: c)
        let h = heading * .pi / 180
        let perp = SIMD2<Double>(cos(h), -sin(h))
        let a = proj.coord(perp * halfWidth)
        let b = proj.coord(perp * -halfWidth)
        return FinishLine(aLat: a.latitude, aLon: a.longitude, bLat: b.latitude, bLon: b.longitude, heading: heading)
    }
}

/// Cap (degrés) pour aller de `from` vers `to`.
func bearing(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) -> Double {
    let p = Projector(origin: from).point(to)
    var deg = atan2(p.x, p.y) * 180 / .pi
    if deg < 0 { deg += 360 }
    return deg
}
