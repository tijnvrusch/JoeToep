import Foundation

/// V32 — slim zoeken in de zoekbalk, zoals Arc: losse woorden in elke volgorde, accenten en één tikfout maken niet uit,
/// en wat je vaak of pas nog bezocht staat bovenaan. Pure logica (ook op Linux te testen).
struct RankedPage: Equatable {
    let title: String, url: URL
    let words: [String], host: String, path: String
    var visits: Double
    var bookmarked: Bool

    init(title: String, url: URL, visits: Double = 0, bookmarked: Bool = false) {
        self.title = title; self.url = url; self.visits = visits; self.bookmarked = bookmarked
        words = CommandRanking.words(title)
        host = CommandRanking.bareHost(url)
        path = CommandRanking.fold((url.path.removingPercentEncoding ?? url.path) + (url.query.map { "?" + $0 } ?? ""))
    }
}

enum CommandRanking {
    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased() }
    static func words(_ s: String) -> [String] { fold(s).split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    static func bareHost(_ url: URL) -> String {
        var h = (url.host ?? "").lowercased()
        for p in ["www.", "m."] where h.hasPrefix(p) && h.split(separator: ".").count > 2 { h.removeFirst(p.count) }
        return h
    }
    /// Waarde van één bezoek: hoe recenter, hoe zwaarder.
    static func weight(of date: Date, now: Date) -> Double {
        switch now.timeIntervalSince(date) / 86_400 { case ..<4: 100; case ..<14: 70; case ..<31: 50; case ..<90: 30; default: 10 }
    }

    /// nil = past niet. Elk getypt woord moet ergens passen.
    static func score(_ query: String, _ page: RankedPage) -> Double? {
        let tokens = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return nil }
        var total = 0.0
        for t in tokens {
            guard let best = match(t, page) else { return nil }
            total += best
        }
        // Bezoeken helpen, maar een goede treffer wint altijd van een vaak bezochte slechte.
        return total / Double(tokens.count) + min(30, log2(1 + page.visits / 50) * 6) + (page.bookmarked ? 8 : 0)
    }
    private static func match(_ t: String, _ p: RankedPage) -> Double? {
        if p.host.hasPrefix(t) { return 100 }
        if p.words.contains(t) { return 90 }
        if p.words.contains(where: { $0.hasPrefix(t) }) { return 80 }
        if p.host.contains(t) { return 60 }
        if t.count >= 3, p.words.contains(where: { $0.contains(t) }) { return 45 }
        if t.count >= 3, p.path.contains(t) { return 35 }
        // Eén tikfout, pas vanaf vier letters (anders past alles).
        if t.count >= 4 {
            let site = String(p.host.split(separator: ".").first ?? "")
            if (p.words + [site]).contains(where: { oneTypo(t, $0) }) { return 25 }
        }
        return nil
    }
    /// Scheelt `typed` hooguit één letter (fout, te veel, vergeten of omgedraaid) met het begin van `word`?
    static func oneTypo(_ typed: String, _ word: String) -> Bool {
        let a = Array(typed), w = Array(word)
        guard w.count + 1 >= a.count, a.first == w.first else { return false }   // de eerste letter klopt vrijwel altijd
        for n in [a.count - 1, a.count, a.count + 1] where n >= 3 && n <= w.count { if near(a, Array(w.prefix(n))) { return true } }
        return false
    }
    private static func near(_ a: [Character], _ b: [Character]) -> Bool {
        var i = 0; while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        let ra = a.dropFirst(i), rb = b.dropFirst(i)
        if a.count == b.count {
            if ra.dropFirst().elementsEqual(rb.dropFirst()) { return true }
            return ra.count >= 2 && Array(ra)[0] == Array(rb)[1] && Array(ra)[1] == Array(rb)[0] && ra.dropFirst(2).elementsEqual(rb.dropFirst(2))
        }
        return a.count > b.count ? ra.dropFirst().elementsEqual(rb) : rb.dropFirst().elementsEqual(ra)
    }

    static func top(_ query: String, in pages: [RankedPage], limit: Int) -> [RankedPage] {
        pages.compactMap { p in score(query, p).map { (p, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.visits > $1.0.visits }
            .prefix(limit).map(\.0)
    }

    /// "gith" → "github.com" als je die site vaker bezoekt. Alleen het adres, nooit een zoekopdracht.
    static func completion(_ typed: String, sites: [(host: String, visits: Double)]) -> String? {
        let t = typed.lowercased()
        guard t.count >= 2, !t.contains(where: { $0.isWhitespace || $0 == "/" || $0 == ":" }) else { return nil }
        return sites.filter { $0.host.hasPrefix(t) && $0.host != t && $0.visits >= 100 }.max { $0.visits < $1.visits }?.host
    }
}

/// V32 — rekenen in de zoekbalk: "12,5 * 8", "(3+4)/2", "15% van 80", "2^10". Geen NSExpression: die crasht op rare invoer.
enum QuickMath {
    static func evaluate(_ text: String) -> Double? {
        var s = text.lowercased().trimmingCharacters(in: .whitespaces)
        if s.hasSuffix("=") { s.removeLast() }
        s = s.replacingOccurrences(of: "% van ", with: "%*").replacingOccurrences(of: "% of ", with: "%*")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        guard s.count <= 80, s.contains(where: \.isNumber), s.dropFirst().contains(where: { "+-*/^%".contains($0) }),
              s.allSatisfy({ $0.isASCII && ($0.isNumber || "+-*/^%().".contains($0)) }) else { return nil }
        // Datums, telefoonnummers en versies ("18-12-2026", "06-1234", "1.2.3") zijn geen sommen.
        if s.range(of: #"^\d+(-\d+)+$"#, options: .regularExpression) != nil, !text.contains(" ") { return nil }
        if s.range(of: #"^\d+(/\d+){2,}$"#, options: .regularExpression) != nil { return nil }
        // "24/7" en "50/50" zoek je; met spaties of "=" erbij is het een som.
        if s.range(of: #"^\d+/\d+$"#, options: .regularExpression) != nil, !text.contains(" "), !text.contains("=") { return nil }
        var p = Parser(s: Array(s)); guard let v = p.sum(0), p.i == p.s.count, v.isFinite else { return nil }
        return v
    }
    static func format(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        var s = String(format: "%.8f", v); while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }
    private struct Parser {
        let s: [Character]; var i = 0
        func peek() -> Character? { i < s.count ? s[i] : nil }
        mutating func sum(_ d: Int) -> Double? {
            guard d < 30, var v = product(d) else { return nil }
            while let c = peek(), c == "+" || c == "-" { i += 1; guard let r = product(d) else { return nil }; v = c == "+" ? v + r : v - r }
            return v
        }
        mutating func product(_ d: Int) -> Double? {
            guard var v = power(d) else { return nil }
            while let c = peek(), c == "*" || c == "/" { i += 1; guard let r = power(d) else { return nil }; v = c == "*" ? v * r : v / r }
            return v
        }
        mutating func power(_ d: Int) -> Double? {
            guard d < 30, let v = unary(d) else { return nil }
            if peek() == "^" { i += 1; guard let r = power(d + 1) else { return nil }; return pow(v, r) }
            return v
        }
        mutating func unary(_ d: Int) -> Double? {
            guard d < 30 else { return nil }
            if peek() == "-" { i += 1; return power(d + 1).map { -$0 } }
            var v: Double
            if peek() == "(" { i += 1; guard let x = sum(d + 1), peek() == ")" else { return nil }; i += 1; v = x }
            else {
                let start = i; while let c = peek(), c.isNumber || c == "." { i += 1 }
                guard i > start, let x = Double(String(s[start..<i])) else { return nil }; v = x
            }
            while peek() == "%" { i += 1; v /= 100 }
            return v
        }
    }
}

/// V32 — antwoord van een suggestiedienst: ["vraag", ["a", "b", …], …].
enum SearchSuggestParser {
    static func parse(_ data: Data, query: String, limit: Int) -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [Any], root.count > 1, let list = root[1] as? [Any] else { return [] }
        let q = CommandRanking.fold(query).trimmingCharacters(in: .whitespaces)
        var seen: Set<String> = [q], out: [String] = []
        for case let s as String in list {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.count < 120, seen.insert(CommandRanking.fold(t)).inserted else { continue }
            out.append(t); if out.count == limit { break }
        }
        return out
    }
}
