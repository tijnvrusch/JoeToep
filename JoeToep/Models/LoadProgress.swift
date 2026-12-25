import Foundation

/// V34.1 — de laadstreep in de adrespil van de iPhone, als formule. WebKit meldt zijn voortgang in grove sprongen (0,1 → 0,5,
/// dan seconden niets, dan klaar). Hier hoort bij elk moment een plek én een vaart: een melding buigt de beweging om zonder
/// knik, en omdat alles vooruit uit te rekenen is, speelt Core Animation de streep zelf af (zie FluidProgressBar).
///
///     plek = top − (top − glijden) · kruipen − aanloop
///
/// Glijden is een kritisch gedempte veer naar het laatste doel. Kruipen is een rest die steeds langzamer krimpt en nooit op is.
/// Ze lopen allebei maar één kant op: de streep gaat nooit terug, staat nooit stil en komt tijdens het laden niet voorbij `top`.
/// Tijden zijn seconden op één doorlopende klok; plekken lopen van 0 tot 1 (de volle breedte van de pil).
struct LoadProgress: Equatable {
    static let first = 0.08, base = 0.10   // het eerste beeld, en waar hij na ± 70 ms is
    static let top = 0.92
    static let reach = 0.86                // WebKit's 0…1 wordt 0…0,86, zodat er altijd iets overblijft om naartoe te kruipen
    static let spring = 3.6                // 63 % van een sprong na ± 0,6 s
    static let creep = 0.65, pace = 10.0   // begint met 0,053 per seconde, na 30 s nog 0,005
    static let runUp = 0.025, appear = 0.06
    static let fade = 0.4                  // Safari's uitdoven: een halve cosinus
    static let blink = 0.1                 // korter dan dit was het geen echte lading (geblokkeerd adres, anker)
    static let pause = 1.0 / 30            // zo lang wacht de raket: begint er meteen iets nieuws, dan loopt de streep gewoon door

    let start: Double
    /// Het doel van het glijden, en hoe ver we daar op `since` nog vanaf waren (met de vaart waarmee dat veranderde).
    private var goal = Self.base, lag = 0.0, lagSpeed = 0.0, since: Double
    /// Sinds wanneer WebKit echt laadt (een schatting onder de 1), en of hij daarna 1,0 meldde. Vooraf staat er vaak nog de 1,0
    /// van de vorige pagina: die telt niet. Een 1,0 is ook nooit zelf het einde, alleen de voorwaarde voor een raket.
    private var real: Double?, complete = false
    private struct Ending: Equatable { var asked, at, from, speed, shown: Double; var rocket: Double? }
    private var ending: Ending?

    init(at t: Double, estimate: Double = 1) { start = t; since = t; report(estimate, at: t) }
    /// Een lading die al bezig was (je wisselt naar een tab die nog laadt): meteen op de plek die erbij hoort.
    init(joining estimate: Double, at t: Double) {
        guard estimate > 0.12, estimate < 1 else { self.init(at: t, estimate: estimate); return }   // nog niets bekend: gewoon beginnen
        self.init(at: t - 1, estimate: 0.1)
        since = t; goal = max(goal, target(estimate, t))
    }

    // MARK: Meldingen

    /// Een nieuwe schatting van WebKit. Geeft true als de beweging daardoor verandert; een lagere (doorverwijzing) doet niets.
    @discardableResult mutating func report(_ estimate: Double, at t: Double) -> Bool {
        guard ending == nil, estimate.isFinite, estimate >= 0 else { return false }
        let now = max(t, since), wanted = target(estimate, now)
        complete = estimate >= 1 && real != nil
        guard estimate < 1 else { return false }
        if real == nil { real = now }
        guard wanted > goal + 0.001 else { return false }
        let g = gap(now)
        lag = g.left + wanted - goal; lagSpeed = g.speed; goal = wanted; since = now
        return true
    }
    /// Het laden is voorbij: naar het eind schieten, of (gestopt, mislukt, te kort, rustige animaties) uitdoven waar hij is.
    mutating func end(at t: Double, rocket: Bool = true) {
        guard ending == nil else { return }
        let asked = max(t, since), flies = rocket && complete && asked - (real ?? asked) >= Self.blink
        let at = flies ? asked + Self.pause : asked, now = loading(at)
        ending = Ending(asked: asked, at: at, from: now.value, speed: now.speed, shown: opacity(at: at), rocket: flies ? 0.12 + 0.06 * (1 - now.value) : nil)
    }
    /// Er begint iets nieuws voordat het einde te zien was (een pagina die je meteen doorstuurt): dezelfde streep loopt door.
    mutating func goOn(at t: Double) -> Bool {
        guard let e = ending, t <= e.asked + Self.pause else { return false }
        ending = nil; complete = false
        return true
    }

    // MARK: Aflezen

    var isEnding: Bool { ending != nil }
    var flies: Bool { ending?.rocket != nil }
    /// Vanaf dan is er niets meer te zien.
    var over: Double? { ending.map { $0.at + Self.fade } }
    func value(at t: Double) -> Double { state(t).value }
    func speed(at t: Double) -> Double { state(t).speed }
    func opacity(at t: Double) -> Double {
        if let e = ending, t >= e.at { return e.shown * (1 + cos(.pi * min(1, (t - e.at) / Self.fade))) / 2 }
        return min(1, max(0, (t - start) / Self.appear))
    }
    /// Vanaf dan is het alleen nog kruipen.
    var settled: Double { lag > 0.001 ? since + 2.4 : start + 0.25 }

    /// Momenten om de beweging op te bemonsteren; ertussen trekt Core Animation een rechte lijn.
    static func ticks(from a: Double, to b: Double) -> [Double] {
        let n = max(1, Int(((b - a) * 120).rounded(.up)))
        return (0...n).map { a + (b - a) * Double($0) / Double(n) }
    }
    /// Voor het kruipen: steeds verder uit elkaar, tien minuten vooruit.
    static func creepTicks(from a: Double) -> [Double] {
        var all = [a], step = 0.1
        while all[all.count - 1] < a + 600 { all.append(all[all.count - 1] + step); step *= 1.1 }
        return all
    }

    // MARK: Rekenwerk

    private func target(_ estimate: Double, _ t: Double) -> Double { Self.top - (Self.top - Self.reach * min(1, estimate)) / rest(t) }
    private func rest(_ t: Double) -> Double { pow(1 + max(0, t - start) / Self.pace, -Self.creep) }
    private func gap(_ t: Double) -> (left: Double, speed: Double) {
        let s = max(0, t - since), push = lagSpeed + Self.spring * lag, e = exp(-Self.spring * s)
        return ((lag + push * s) * e, (lagSpeed - Self.spring * push * s) * e)
    }
    private func loading(_ t: Double) -> (value: Double, speed: Double) {
        let age = max(0, t - start), g = gap(t), r = rest(t), left = (Self.top - goal + g.left) * r
        let run = (Self.base - Self.first) * exp(-age / Self.runUp)
        return (Self.top - left - run, left * Self.creep / (Self.pace + age) - g.speed * r + run / Self.runUp)
    }
    private func state(_ t: Double) -> (value: Double, speed: Double) {
        guard let e = ending, t > e.at else { return loading(t) }
        guard let d = e.rocket else {   // op zijn plek: de vaart loopt er in een oogwenk uit
            let left = exp(-(t - e.at) / 0.06)
            return (e.from + e.speed * 0.06 * (1 - left), e.speed * left)
        }
        // De raket: één derdegraads kromme die de vaart overneemt en met nog een beetje vaart het eind haalt (zoals Safari).
        let s = (t - e.at) / d, way = 1 - e.from, a = e.speed * d / way, b = 0.2
        guard s < 1 else { return (1, 0) }
        let h = s * s * (3 - 2 * s) + a * s * (1 - s) * (1 - s) - b * s * s * (1 - s)
        return (e.from + way * h, way / d * (6 * s * (1 - s) + a * (1 - s) * (1 - 3 * s) - b * s * (2 - 3 * s)))
    }
}
