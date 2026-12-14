// V22.2 — Eén plek voor korte UI-animaties: altijd extra snel, en met "Animaties uit" echt direct.
import SwiftUI

enum Motion {
    static var off: Bool {
        // V27: het batterijprofiel kan animaties ook uitzetten (zonder je eigen keuze te overschrijven).
        UserDefaults.standard.string(forKey: "animationStyleV15") == "off" || UserDefaults.standard.bool(forKey: "powerAnimationsOffV27")
    }
    /// Snelheid uit Instellingen (standaard 1,6×).
    static var speed: Double { max(0.25, UserDefaults.standard.object(forKey: "animationSpeedV16") as? Double ?? 1.6) }
    /// Korte, strakke overgang (basis in seconden bij snelheid 1×). nil = zonder animatie.
    static func quick(_ base: Double = 0.2) -> Animation? {
        // V30: vloeiende veer zoals Safari (iets langer en zonder harde stop) i.p.v. een korte "snappy" knip.
        off ? nil : .smooth(duration: max(0.14, base * 1.35 / speed), extraBounce: 0.02)
    }
    /// V29: veerkrachtige overgang (adresbalk, tabs) — volgt dezelfde snelheid en "animaties uit".
    static func spring(_ base: Double = 0.42) -> Animation? {
        off ? nil : .spring(response: max(0.12, base * 0.8 / speed * 1.4), dampingFraction: 0.86)
    }
    /// V29.3: veer na een veeg die je vaart overneemt (`velocity` = deel van de resterende afstand per seconde),
    /// zodat de pagina zonder schok doorloopt waar je vingers ophielden. Licht verend, zoals Arc.
    static func swipe(velocity: Double = 0) -> Animation? {
        off ? nil : .interpolatingSpring(duration: max(0.22, 0.52 / speed * 1.1), bounce: 0.1, initialVelocity: velocity)
    }
    static func fade(_ base: Double = 0.15) -> Animation? {
        off ? nil : .easeOut(duration: max(0.05, base * 0.7 / speed))
    }
}

/// V29.3: knoppen geven meteen gevoel: even iets kleiner bij indrukken, verend terug bij loslaten.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.9
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.off ? scale : 1)
            .animation(configuration.isPressed ? Motion.quick(0.12) : Motion.spring(0.3), value: configuration.isPressed)
    }
}
