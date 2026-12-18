// V31 — Regels voor de audiosessie op iPhone/iPad, los van AVFoundation zodat ze te testen zijn.
import Foundation

enum AudioPolicy {
    /// Vooraf activeren = iOS laat je AirPods al naar de iPhone wisselen vóór het eerste geluid. Zonder dat begint dat
    /// wisselen pas bij het eerste geluid, en komt dat de eerste seconden uit de luidspreker.
    /// Nooit als er al iets speelt (hier of in een andere app): dan is de route er al en zouden we iets onderbreken.
    static func shouldPrewarm(isPlaybackPage: Bool, visible: Bool, appActive: Bool, anyTabPlaying: Bool,
                              otherAudio: Bool, sinceLast: TimeInterval) -> Bool {
        isPlaybackPage && visible && appActive && !anyTabPlaying && !otherAudio && sinceLast > 2
    }
    /// De sessie weer loslaten als er niets speelt en de app naar de achtergrond is.
    static func shouldRelease(warmed: Bool, anyTabPlaying: Bool, inPiP: Bool, appActive: Bool) -> Bool {
        warmed && !anyTabPlaying && !inPiP && !appActive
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
