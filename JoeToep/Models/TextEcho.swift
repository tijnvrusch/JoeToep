import Foundation

/// V34 — houdt een tekstveld en de rest van de app gelijk zonder ooit een getypte letter te verliezen.
/// SwiftUI hertekent soms nog een keer met een iets oudere tekst. V32 zag dat aan voor een wijziging van buiten en zette
/// die oude tekst terug: typte je intussen door, dan was er een letter weg. Vooral bij autocorrectie en bij "spatie wordt
/// leesteken", want dan volgen er een paar wijzigingen binnen enkele milliseconden.
/// Hier telt alles wat het veld zelf nog maar net doorgaf als oud nieuws; alleen echt andere tekst komt van buiten.
struct TextEcho {
    /// Wat het veld doorgaf en waarvan het nieuwste nog niet terug is gezien.
    private(set) var recent: [String]
    init(_ start: String) { recent = [start] }

    /// Het veld kreeg nieuwe tekst van het toetsenbord.
    mutating func typed(_ text: String) {
        guard recent.last != text else { return }
        recent.append(text)
        if recent.count > 80 { recent.removeFirst(recent.count - 80) }
    }
    /// De app hertekent met deze tekst. true = echt van buiten (wissen, aanvullen): zet hem in het veld.
    mutating func shouldWrite(_ text: String) -> Bool {
        if text == recent.last { recent = [text]; return false }
        if recent.contains(text) { return false }
        recent = [text]; return true
    }
    /// Van buiten gezet zonder hertekening.
    mutating func reset(_ text: String) { recent = [text] }
}
