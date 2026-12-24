import Foundation

/// V33 — wanneer dit apparaat een video van een ander apparaat mag overnemen. Pure regels, ook getest op Linux.
enum TakeoverRules {
    /// V33: mag het actief worden van de app een video van een ander apparaat overnemen?
    /// Een alarm, Siri, een melding of het bedieningspaneel maakt de app alleen even inactief — dat is geen "ik pak dit
    /// apparaat". Ook niet als je de telefoon net ontgrendelde (een alarm uitzetten, op de klok kijken): dan stond JoeToep
    /// toevallig nog open. Een tik in de app neemt dan alsnog over.
    static func activationMayTakeOver(wasInBackground: Bool, sinceUnlock: Double?, sinceInterruption: Double?) -> Bool {
        guard wasInBackground else { return false }
        if let sinceUnlock, sinceUnlock >= 0, sinceUnlock < 4 { return false }
        if let sinceInterruption, sinceInterruption >= 0, sinceInterruption < 60 { return false }
        return true
    }

    /// V33: de stempel waarmee "speelt hier" voorrang krijgt. Gaat een video na een alarm of telefoontje vanzélf verder,
    /// dan is dat geen nieuwe keuze: de oude stempel blijft. Anders pauzeerde hij het apparaat waar je intussen keek.
    static func playStamp(previous: UInt64, fresh: UInt64, resumedAfterInterruption: Bool) -> UInt64 {
        resumedAfterInterruption && previous > 0 ? previous : fresh
    }
}
