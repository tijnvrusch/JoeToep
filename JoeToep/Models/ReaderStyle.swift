// V34.3 — De leesweergave: hoe hij eruitziet, hoe lang het lezen duurt en hoe hij voorleest. Alleen rekenregels.
import Foundation

struct ReaderStyle: Equatable, Codable, Sendable {
    enum Theme: String, Codable, CaseIterable, Identifiable, Sendable {
        case auto, light, sepia, dark
        var id: String { rawValue }
        var title: String { switch self { case .auto: "Automatic"; case .light: "Light"; case .sepia: "Sepia"; case .dark: "Dark" } }
    }
    enum Font: String, Codable, CaseIterable, Identifiable, Sendable {
        case serif, sans, rounded
        var id: String { rawValue }
        var title: String { switch self { case .serif: "Serif"; case .sans: "Sans"; case .rounded: "Rounded" } }
    }
    var size: Double = 19
    var theme: Theme = .auto
    var font: Font = .serif
    static let sizes: ClosedRange<Double> = 14...34
    static let step: Double = 2
    static let key = "readerStyleV343"

    init(size: Double = 19, theme: Theme = .auto, font: Font = .serif) { self.size = Self.fitting(size); self.theme = theme; self.font = font }
    /// Eén onbekende keuze (nieuwere versie) kost niet de rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = Self.fitting((try? c.decodeIfPresent(Double.self, forKey: .size)) ?? 19)
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? .auto
        font = (try? c.decodeIfPresent(Font.self, forKey: .font)) ?? .serif
    }
    private static func fitting(_ size: Double) -> Double { size.isFinite ? min(max(size, sizes.lowerBound), sizes.upperBound) : 19 }
    mutating func grow(_ steps: Int) { size = Self.fitting(size + Double(steps) * Self.step) }
    var canGrow: Bool { size < Self.sizes.upperBound }
    var canShrink: Bool { size > Self.sizes.lowerBound }

    static func load(_ defaults: UserDefaults = .standard) -> ReaderStyle {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ReaderStyle.self, from: $0) } ?? ReaderStyle()
    }
    func save(_ defaults: UserDefaults = .standard) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }
    /// Voor reader.js. Alleen vaste woorden en een getal: er kan niets van een pagina in terechtkomen.
    var script: String { "{size:\(Int(size.rounded())),theme:\"\(theme.rawValue)\",font:\"\(font.rawValue)\"}" }
}

/// Voorlezen: waar begint hij, hoe snel, met welke stem.
enum ReadAloud {
    static let rates: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]
    static let rateKey = "readerVoiceRateV343"
    static func rate(_ defaults: UserDefaults = .standard) -> Double {
        let saved = defaults.double(forKey: rateKey)
        return rates.contains(saved) ? saved : 1
    }
    static func nextRate(after rate: Double) -> Double { rates.first { $0 > rate + 0.001 } ?? rates[0] }
    static func label(_ rate: Double) -> String { (rate == rate.rounded() ? String(Int(rate)) : String(rate)) + "×" }
    /// De spraakmotor van Apple rekent van 0 tot 1 met 0,5 als gewoon; daarboven loopt het veel sneller op dan het getal zegt.
    static func engineRate(_ rate: Double) -> Float { Float(rate <= 1 ? 0.5 - (1 - rate) * 0.3 : 0.5 + (rate - 1) * 0.14) }

    /// Wat er na `offset` tekens (UTF-16, zo telt de spraakmotor) nog voorgelezen moet worden, vanaf het begin van een woord.
    static func rest(of text: String, from offset: Int) -> (text: String, skipped: Int) {
        let units = text.utf16
        guard offset > 0 else { return (text, 0) }
        guard offset < units.count else { return ("", units.count) }
        var index = units.index(units.startIndex, offsetBy: offset)
        // Nooit midden in een teken (emoji) knippen.
        while index > units.startIndex, String.Index(index, within: text) == nil { index = units.index(before: index) }
        while index > text.startIndex, !text[text.index(before: index)].isWhitespace { index = text.index(before: index) }
        return (String(text[index...]), units.distance(from: units.startIndex, to: index))
    }

    /// Kiest de stem: eerst jouw eigen streek van die taal (nl-BE, en-GB), dan de gebruikelijke, anders wat er is.
    static func voiceLanguage(for language: String, preferred: [String], available: [String]) -> String? {
        let code = base(language)
        guard !code.isEmpty else { return nil }
        let fits = available.filter { base($0) == code }
        guard !fits.isEmpty else { return nil }
        let wishes = (language.contains("-") ? [language] : []) + preferred.filter { base($0) == code } + [usual[code] ?? "\(code)-\(code.uppercased())"]
        for wish in wishes { if let hit = fits.first(where: { $0.caseInsensitiveCompare(wish) == .orderedSame }) { return hit } }
        return fits.sorted().first
    }
    private static let usual = ["en": "en-US", "nl": "nl-NL", "pt": "pt-BR", "zh": "zh-CN", "sv": "sv-SE", "da": "da-DK", "nb": "nb-NO", "no": "nb-NO",
                                "ja": "ja-JP", "ko": "ko-KR", "el": "el-GR", "cs": "cs-CZ", "uk": "uk-UA", "ar": "ar-001", "he": "he-IL", "hi": "hi-IN"]
    private static func base(_ language: String) -> String { language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? "" }
}
