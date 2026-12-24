import Foundation

/// V34 — houdt een tekstveld en de rest van de app gelijk zonder ooit een getypte letter te verliezen.
/// SwiftUI hertekent soms nog een keer met een iets oudere tekst. V32 zag dat aan voor een wijziging van buiten en zette
/// die oude tekst terug: typte je intussen door, dan was er een letter weg. Vooral bij autocorrectie en bij "spatie wordt
/// leesteken", want dan volgen er een paar wijzigingen binnen enkele milliseconden.
/// Hier telt alles wat het veld zelf nog maar net doorgaf als oud nieuws; alleen echt andere tekst komt van buiten.
/// Zo'n oude tekst kan dezelfde zijn als de nieuwste (spatie weg, spatie terug), dus "gezien" is geen reden om te vergeten:
/// alleen de tijd is dat.
struct TextEcho {
    /// Zo lang kan een hertekening hooguit achterlopen (ruim genomen; echt gaat het om milliseconden).
    static let window = 1.5
    /// Wat er de laatste tijd in het veld stond; het nieuwste achteraan.
    private(set) var recent: [(text: String, at: Double)]
    init(_ start: String, now: Double = Self.clock) { recent = [(start, now)] }
    static var clock: Double { ProcessInfo.processInfo.systemUptime }

    private mutating func add(_ text: String, _ now: Double) {
        // Het vorige bleef staan tot nu: vanaf nu telt zijn tijd.
        if let last = recent.indices.last { recent[last].at = now }
        recent.removeAll { now - $0.at > Self.window }
        if recent.last?.text != text { recent.append((text, now)) }
        if recent.count > 300 { recent.removeFirst(recent.count - 300) }
    }
    /// Het veld kreeg nieuwe tekst van het toetsenbord.
    mutating func typed(_ text: String, now: Double = Self.clock) { add(text, now) }
    /// De app hertekent met deze tekst. true = echt van buiten (wissen, aanvullen): zet hem in het veld.
    /// Bij false kan het ook een echte wijziging naar een tekst van zonet zijn; daarvoor kijkt het veld even later nog eens.
    mutating func shouldWrite(_ text: String, now: Double = Self.clock) -> Bool {
        if text == recent.last?.text { return false }
        if recent.dropLast().contains(where: { $0.text == text && now - $0.at <= Self.window }) { return false }
        add(text, now); return true
    }
    /// Van buiten gezet zonder hertekening.
    mutating func reset(_ text: String, now: Double = Self.clock) { add(text, now) }
}
