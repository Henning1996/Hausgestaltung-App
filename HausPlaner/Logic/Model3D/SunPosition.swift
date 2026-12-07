import Foundation

/// Punkt oder Richtung im Raum: x nach rechts, y nach oben, z = im Plan nach unten (Meter).
struct Vec3: Equatable {
    var x: Double
    var y: Double
    var z: Double
}

/// Sonnenstand für Mitteldeutschland – genau genug, um Licht und Schatten am Haus zu beurteilen.
enum SunPosition {
    /// Breitengrad, mit dem gerechnet wird (Mitte Deutschlands).
    static let latitude = 51.0

    /// Höhe über dem Horizont und Richtung (0° = Norden, 90° = Osten) in Grad, nach Sonnenzeit.
    static func solar(dayOfYear: Int, solarHour: Double, latitude: Double) -> (elevation: Double, azimuth: Double) {
        let rad = Double.pi / 180
        let declination = 23.44 * sin(2 * .pi * Double(284 + dayOfYear) / 365) * rad
        let hourAngle = 15 * (solarHour - 12) * rad
        let phi = latitude * rad
        let elevation = asin(sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(sin(hourAngle), cos(hourAngle) * sin(phi) - tan(declination) * cos(phi)) / rad + 180
        return (elevation / rad, azimuth.truncatingRemainder(dividingBy: 360))
    }

    /// Sonnenstand zur Uhrzeit in der Monatsmitte; Sommerzeit von April bis Oktober.
    static func at(month: Int, hour: Double) -> (elevation: Double, azimuth: Double) {
        let day = (month - 1) * 30 + 15
        let summerTime = (4...10).contains(month)
        // Deutschland liegt westlich des Zeitzonen-Meridians: Die Sonne ist rund 20 Minuten später dran.
        return solar(dayOfYear: day, solarHour: hour - (summerTime ? 1 : 0) - 0.33, latitude: latitude)
    }

    /// Einheitsvektor vom Haus zur Sonne. `northDegrees`: 0 = Norden im Plan oben, positiv im Uhrzeigersinn.
    static func direction(elevation: Double, azimuth: Double, northDegrees: Double) -> Vec3 {
        let rad = Double.pi / 180
        let theta = northDegrees * rad
        let north = (x: sin(theta), z: -cos(theta))
        let east = (x: cos(theta), z: sin(theta))
        let a = azimuth * rad, e = elevation * rad
        let hx = north.x * cos(a) + east.x * sin(a), hz = north.z * cos(a) + east.z * sin(a)
        return Vec3(x: hx * cos(e), y: sin(e), z: hz * cos(e))
    }
}
