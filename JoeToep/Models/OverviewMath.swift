// V34.1 — iPhone: de rekenkunde achter omhoog vegen naar het tabbladoverzicht, beeld voor beeld nagemeten bij
// Safari (402 × 874 pt). Alleen Foundation, zodat de tests ook zonder simulator draaien.
import Foundation

/// Plek (midden), maat en hoekstraal van de zwevende pagina.
struct OverviewPose: Equatable, Sendable {
    var x = 0.0, y = 0.0, width = 0.0, height = 0.0, radius = 0.0
    func zip(_ o: OverviewPose, _ f: (Double, Double) -> Double) -> OverviewPose {
        OverviewPose(x: f(x, o.x), y: f(y, o.y), width: f(width, o.width), height: f(height, o.height), radius: f(radius, o.radius))
    }
    static func + (a: OverviewPose, b: OverviewPose) -> OverviewPose { a.zip(b, +) }
    static func - (a: OverviewPose, b: OverviewPose) -> OverviewPose { a.zip(b, -) }
    static func * (a: OverviewPose, k: Double) -> OverviewPose { a.zip(a) { v, _ in v * k } }
    /// Grootste verschil in punten (hoekstraal telt niet mee).
    func distance(to o: OverviewPose) -> Double { max(abs(x - o.x), abs(y - o.y), abs(width - o.width), abs(height - o.height)) }
}

/// Gedempte veer in gesloten vorm: op elk moment zijn plek én vaart bekend, dus altijd zonder sprong te onderbreken.
struct OverviewSpring: Equatable, Sendable {
    var omega: Double, damping: Double
    static let open = OverviewSpring(omega: 17, damping: 0.88)        // tabsknop
    static let release = OverviewSpring(omega: 12.5, damping: 0.83)   // loslaten na slepen
    static let close = OverviewSpring(omega: 17, damping: 1)          // kaart → pagina
    static let back = OverviewSpring(omega: 18, damping: 0.9)         // niet ver genoeg
    /// Instelling "snelheid": 1,6 = het tempo van Safari.
    func paced(_ speed: Double) -> OverviewSpring { OverviewSpring(omega: omega * min(3, max(0.3, speed / 1.6)), damping: damping) }

    func state(at time: Double, from: Double, to: Double, velocity v: Double = 0) -> (value: Double, velocity: Double) {
        let t = max(0, time), d = from - to
        if damping >= 0.9999 {
            let k = v + omega * d, e = exp(-omega * t)
            return (to + (d + k * t) * e, (k - omega * (d + k * t)) * e)
        }
        let a = damping * omega, w = omega * (1 - damping * damping).squareRoot(), k = (v + a * d) / w
        let e = exp(-a * t), c = cos(w * t), s = sin(w * t)
        return (to + e * (d * c + k * s), e * ((k * w - a * d) * c - (d * w + a * k) * s))
    }
}

struct OverviewFlight: Equatable, Sendable {
    var from: OverviewPose, to: OverviewPose, velocity = OverviewPose(), spring: OverviewSpring
    /// Naar de pagina toe: hoeken blijven rond tot vlak voor het eind (de pagina zelf is recht).
    var staysRound = false
    func pose(at t: Double) -> OverviewPose {
        var p = each { spring.state(at: t, from: $0, to: $1, velocity: $2).value }
        if staysRound, abs(to.width - from.width) > 1 {
            let k = min(1, max(0, (p.width - from.width) / (to.width - from.width)))
            p.radius = max(0, from.radius + (45 - from.radius) * k) * (1 - pow(k, 8)) + to.radius * pow(k, 8)
        }
        return p
    }
    func velocity(at t: Double) -> OverviewPose { each { spring.state(at: t, from: $0, to: $1, velocity: $2).velocity } }
    private func each(_ f: (Double, Double, Double) -> Double) -> OverviewPose {
        OverviewPose(x: f(from.x, to.x, velocity.x), y: f(from.y, to.y, velocity.y), width: f(from.width, to.width, velocity.width),
                     height: f(from.height, to.height, velocity.height), radius: f(from.radius, to.radius, velocity.radius))
    }
    /// Zo lang tot hij binnen een halve punt van zijn doel blijft.
    var duration: Double {
        var t = min(2, 14 / (spring.omega * spring.damping))
        while t > 0.05, pose(at: t - 0.02).distance(to: to) < 0.5 { t -= 0.02 }
        return t
    }
}

enum OverviewMath {
    enum Axis: Equatable { case undecided, up, sideways }
    /// De eerste punten omhoog doen nog niets, zodat een tik of schuine veeg rustig blijft.
    static let slack = 20.0
    static func scale(up: Double) -> Double { 1 - 0.59 * tanh(max(0, up - slack) / 302) }
    static func rise(up: Double) -> Double { max(0, up - slack) / 3 }
    /// Verandering van de schaal per punt.
    static func slope(up: Double) -> Double { !(up > slack) ? 0 : -0.59 / 302 / pow(cosh((up - slack) / 302), 2) }

    /// Eén keer per gebaar gekozen: omhoog of opzij, met een duidelijke voorkeur.
    static func axis(dx: Double, dy: Double) -> Axis {
        let side = abs(dx), up = -dy
        if up >= 10, up > side * 1.2 { return .up }
        if side >= 10, side > abs(dy) * 1.2 { return .sideways }
        if up >= 22, up >= side { return .up }
        if side >= 22, side > abs(dy) { return .sideways }
        return .undecided
    }
    /// De pagina bij deze vingerstand.
    static func dragged(_ page: OverviewPose, up: Double, dx: Double) -> OverviewPose {
        let s = scale(up: up)
        return OverviewPose(x: page.x + dx, y: page.y - rise(up: up), width: page.width * s, height: page.height * s, radius: 55 * s)
    }
    /// Loslaten: ver genoeg, of met genoeg vaart omhoog (`speed` in pt/s, omhoog positief).
    static func opens(up: Double, speed: Double) -> Bool { up + speed * (speed < 0 ? 0.3 : 0.2) >= 57 }
    /// Vaart van de pagina bij loslaten. Safari geeft de krimp een extra zet; daardoor schiet een snelle veeg even door.
    static func velocity(_ page: OverviewPose, up: Double, speed: Double, side: Double) -> OverviewPose {
        let v = min(3000, max(-3000, speed)), k = slope(up: max(up, slack + 1)) * v * (v > 0 ? 4 : 1)
        return OverviewPose(x: min(2500, max(-2500, side)), y: -v / 3, width: page.width * k, height: page.height * k)
    }
    /// Schaal van de inhoud: vult het kader, bovenkant blijft boven (net als het plaatje op de kaart).
    static func fill(_ pose: OverviewPose, page: OverviewPose) -> Double { max(pose.width / max(1, page.width), pose.height / max(1, page.height)) }
}
