import Foundation

/// V33 — slapende tabs: een tab die je een tijd niet gebruikt, geeft zijn webproces (vaak honderden MB) terug. Hij blijft
/// gewoon staan en komt op dezelfde plek terug zodra je hem opent. Pure regels, los te testen.
enum SleepDelay: Int, CaseIterable, Identifiable, Sendable {
    case off = 0, m5 = 5, m15 = 15, m30 = 30, h1 = 60, h4 = 240
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .off: "Never"
        case .m5: "5 minutes"
        case .m15: "15 minutes"
        case .m30: "30 minutes"
        case .h1: "1 hour"
        case .h4: "4 hours"
        }
    }
    static let key = "tabSleepMinutesV33"
    static func stored(_ d: UserDefaults = .standard) -> SleepDelay { (d.object(forKey: key) as? Int).flatMap(SleepDelay.init) ?? .m30 }
}

struct SleepCandidate: Equatable {
    var id: UUID
    var lastActive: Date
    var site: String?
    var loaded = true               // heeft een pagina in het geheugen
    var asleep = false
    var visible = false             // geselecteerd, of zichtbaar in Split View/Peek
    var busy = false                // speelt, PiP, laadt, camera/microfoon, download
    var pinned = false
    var isPrivate = false           // privépagina's zijn na het stoppen niet te herstellen
}

enum MemoryPressure: Int, Comparable, Sendable {
    case normal, warning, critical
    static func < (a: MemoryPressure, b: MemoryPressure) -> Bool { a.rawValue < b.rawValue }
}

enum SleepRules {
    static let exceptionsKey = "tabSleepNeverSitesV33"
    static func exceptions(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: exceptionsKey) ?? []) }
    static func setException(_ site: String, _ on: Bool, _ d: UserDefaults = .standard) {
        var all = exceptions(d); if on { all.insert(site) } else { all.remove(site) }
        d.set(all.sorted(), forKey: exceptionsKey)
    }

    /// Mag deze tab überhaupt slapen? (Los van hoe lang hij stil is.)
    static func allowed(_ c: SleepCandidate, exceptions: Set<String>) -> Bool {
        c.loaded && !c.asleep && !c.visible && !c.busy && !c.isPrivate && !(c.site.map(exceptions.contains) ?? false)
    }

    /// Welke tabs nu gaan slapen, langst ongebruikte eerst.
    /// Normaal: na de ingestelde tijd, vastgezette tabs blijven wakker. Geheugen krap: na 2 minuten. Kritiek: alles wat mag.
    static func due(_ all: [SleepCandidate], delay: SleepDelay, pressure: MemoryPressure = .normal, exceptions: Set<String> = [], now: Date = Date()) -> [UUID] {
        guard delay != .off || pressure == .critical else { return [] }
        let wait: Double = switch pressure { case .normal: Double(delay.rawValue) * 60; case .warning: min(120, Double(delay.rawValue) * 60); case .critical: 0 }
        return all.filter { c in
            allowed(c, exceptions: exceptions) && (!c.pinned || pressure == .critical) && now.timeIntervalSince(c.lastActive) >= wait
        }
        .sorted { $0.lastActive < $1.lastActive }.map(\.id)
    }
}

/// V33 — processortijd van een webproces → percentage, uit twee metingen.
struct CPUMeter {
    private var last: [Int32: (seconds: Double, at: Date)] = [:]
    mutating func percent(pid: Int32, seconds: Double, now: Date = Date()) -> Double? {
        defer { last[pid] = (seconds, now) }
        guard let p = last[pid], now.timeIntervalSince(p.at) > 0.2, seconds >= p.seconds else { return nil }
        return (seconds - p.seconds) / now.timeIntervalSince(p.at) * 100
    }
    mutating func keep(_ pids: Set<Int32>) { last = last.filter { pids.contains($0.key) } }
}

enum ByteText {
    static func megabytes(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1000 ? String(format: "%.1f GB", mb / 1024) : "\(Int(mb.rounded())) MB"
    }
}

/// V33 — "3:07", "1:02:09".
enum MediaClock {
    /// V34: deel van het geheel, altijd tussen 0 en 1.
    static func fraction(_ part: Double, of whole: Double) -> Double {
        guard whole.isFinite, whole > 0, part.isFinite else { return 0 }
        return min(1, max(0, part / whole))
    }
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(min(seconds, 3_599_999)), h = s / 3600, m = s / 60 % 60   // V34: hooguit 999:59:59; een kapotte pagina meldt soms een onmogelijk getal
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
    }
}

/// V34 — welke tab de minispeler op de iPhone toont. De tab die je ziet nooit: die heeft zijn eigen speler.
enum MiniPlayerRule {
    static func pick(playing: [UUID], last: UUID?, selected: UUID) -> UUID? {
        if let other = playing.first(where: { $0 != selected }) { return other }
        // Speelt de tab die je ziet zelf, dan is een oude, gepauzeerde video niet interessant.
        guard playing.isEmpty, let last, last != selected else { return nil }
        return last
    }
}

/// V34.1 — mag er een leeg webproces (±20 MB) klaarstaan voor de volgende tab?
enum WarmProcessRule {
    static func allowed(lowPower: Bool, background: Bool, sinceWarning: Double?) -> Bool {
        !lowPower && !background && (sinceWarning ?? .infinity) > 120
    }
}
