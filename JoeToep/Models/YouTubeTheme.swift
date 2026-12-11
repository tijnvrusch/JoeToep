// V28 — YouTube echt in donker thema laden. Alleen het `dark`-attribuut zetten (zoals voorheen) maakte bij
// YouTube's nieuwe knoppen de achtergrond licht terwijl de tekst licht bleef: "Subscribe" was onleesbaar.
// De voorkeur zit in de PREF-cookie: f6 is een hexadecimaal vlaggenveld, 0x400 = donker. Pure logica.
import Foundation

enum YouTubeTheme {
    static let darkFlag: UInt64 = 0x400
    /// PREF-waarde met donker aan; alle andere voorkeuren blijven staan. nil = stond al goed.
    static func darkPreference(_ current: String?) -> String? {
        var parts = (current ?? "").split(separator: "&").map(String.init)
        if let i = parts.firstIndex(where: { $0.hasPrefix("f6=") }) {
            let flags = UInt64(parts[i].dropFirst(3), radix: 16) ?? 0
            guard flags & darkFlag == 0 else { return nil }
            parts[i] = "f6=" + String(flags | darkFlag, radix: 16)
        } else { parts.append("f6=400") }
        return parts.joined(separator: "&")
    }
}
