// V31 — Regels voor de audiosessie op iPhone/iPad, los van AVFoundation zodat ze te testen zijn.
import Foundation

/// Onthoudt of je AirPods (of een andere draadloze koptelefoon) net nog in gebruik waren.
/// Gemeten op een iPhone met AirPods Pro: iOS wisselt pas ±1 s ná het eerste geluid van de luidspreker naar de AirPods.
/// Die seconde houdt JoeToep de video stil. Komt de koptelefoon niet, dan vergeten we hem tot hij weer gezien is:
/// je mist dus hooguit één keer het begin.
struct HeadphoneMemory: Equatable {
    static let wireless: Set<String> = ["BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP"]
    static let maxHold: TimeInterval = 2.2
    static let remember: TimeInterval = 3600
    private(set) var lastSeen: Date?
    init(lastSeen: Date? = nil) { self.lastSeen = lastSeen }

    mutating func note(outputs: [String], at now: Date = Date()) { if !Self.wireless.isDisjoint(with: outputs) { lastSeen = now } }
    mutating func missed() { lastSeen = nil }
    /// Nu stil houden: route is alleen de luidspreker, terwijl de koptelefoon er het laatste uur nog was.
    func shouldHold(outputs: [String], at now: Date = Date()) -> Bool {
        guard outputs == ["Speaker"], let lastSeen else { return false }
        return now.timeIntervalSince(lastSeen) < Self.remember
    }
}

/// V34.2: welke onderbrekingen (telefoontje, alarm, Siri) JoeToep doorgeeft aan de pagina. Uit PlaybackSessionController gehaald om te testen.
/// V31.1: vlak na de start is een onderbreking WebKit's eigen sessie die de onze aflost, geen telefoontje.
struct InterruptionFilter: Equatable {
    static let startup: TimeInterval = 1.5
    private var ignoring = false
    /// Er begint een onderbreking. Waar = echt, doorgeven.
    mutating func began(startedAt: Date?, at now: Date = Date()) -> Bool {
        if let startedAt, now.timeIntervalSince(startedAt) < Self.startup { ignoring = true; return false }
        ignoring = false   // iOS belooft geen einde bij elk begin: wat nog openstond, telt niet voor deze
        return true
    }
    /// Er eindigt een onderbreking. Waar = hoort bij een echte, doorgeven.
    mutating func ended() -> Bool {
        if ignoring { ignoring = false; return false }
        return true
    }
}

/// Klein logboek (laatste regels) van route, onderbrekingen en pauzes. Geen adressen of titels.
struct RingLog {
    private(set) var lines: [String] = []
    let limit: Int
    init(limit: Int = 300) { self.limit = limit }
    mutating func add(_ line: String, at date: Date = Date()) {
        lines.append("\(ISO8601DateFormatter().string(from: date)) \(line)")
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }
}

/// V31.2: waar een video verdergaat na heropenen of vernieuwen. Was hij afgelopen, dan weer bij het begin;
/// anders stond hij op de laatste seconde en leek een tik op ▶ niets te doen.
enum ResumeRule {
    static func start(time: Double, duration: Double?, ended: Bool = false) -> Double {
        if ended { return 0 }
        guard let duration, duration.isFinite, duration > 5 else { return time }   // livestream of heel kort: niets aanpassen
        return time >= duration - 1.5 ? 0 : time
    }
}
