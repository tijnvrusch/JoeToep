// V31 — "Browse for Me" (zoals in Arc Search): één vraag → JoeToep zoekt, leest de beste pagina's en maakt er één
// overzicht van, met bronnen. Dit bestand is het pure deel (uitslagen en pagina's ontleden, samenvoegen): alleen
// Foundation, testbaar op Linux. Ophalen gebeurt in Support/BrowseForMeModel.swift.
import Foundation

enum BrowseForMe {
    struct Hit: Equatable, Sendable { var title: String; var url: URL; var snippet: String }
    struct Point: Equatable, Sendable, Identifiable { var text: String; var source: Int; var id: String { "\(source)|\(text)" } }
    struct Source: Equatable, Sendable, Identifiable { var hit: Hit; var page: PageContent?; var id: URL { hit.url } }
    struct Report: Equatable, Sendable { var lead: String; var points: [Point]; var sources: [Source] }

    static func searchURL(_ query: String) -> URL? {
        var parts = URLComponents(string: "https://html.duckduckgo.com/html/")
        parts?.queryItems = [URLQueryItem(name: "q", value: query)]
        // "+" moet als %2B mee, anders leest de server een spatie ("c++").
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        return parts?.url
    }

    /// Zoekresultaten uit de eenvoudige resultatenpagina; advertenties en dubbele sites vallen weg.
    static func hits(fromResults html: String, limit: Int = 5) -> [Hit] {
        var list: [Hit] = [], hosts = Set<String>()
        for block in html.components(separatedBy: "class=\"result__a\"").dropFirst() {
            guard list.count < limit, let href = between(block, "href=\"", "\""), let url = target(decode(href)),
                  let host = url.host?.lowercased().replacingOccurrences(of: "www.", with: "") else { continue }
            // Video's, en pagina's die zonder inloggen niets laten lezen.
            let skip = ["youtube.com", "youtu.be", "facebook.com", "instagram.com", "tiktok.com", "x.com", "twitter.com", "pinterest.com", "linkedin.com"]
            guard !skip.contains(where: { host == $0 || host.hasSuffix("." + $0) }), hosts.insert(host).inserted else { continue }
            let title = between(block, ">", "</a>").map(plain) ?? host
            let snippet = block.range(of: "result__snippet").flatMap { between(String(block[$0.upperBound...]), ">", "</a>") }.map(plain) ?? ""
            list.append(Hit(title: title, url: url, snippet: snippet))
        }
        return list
    }
    /// Doorverwijslink van de zoekmachine → het echte adres. Alleen http(s), geen advertentielinks.
    static func target(_ href: String) -> URL? {
        let full = href.hasPrefix("//") ? "https:" + href : href
        guard let url = URL(string: full), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if parts.host?.hasSuffix("duckduckgo.com") == true {
            guard parts.path == "/l/", let real = parts.queryItems?.first(where: { $0.name == "uddg" })?.value else { return nil }
            return target(real)
        }
        return ["http", "https"].contains(parts.scheme?.lowercased() ?? "") && parts.host != nil ? url : nil
    }

    /// Leesbare tekst van een pagina: alinea's, koppen en lijsten; menu's, scripts en voetteksten eruit.
    static func page(fromHTML html: String, url: URL) -> PageContent {
        var body = String(html.prefix(1_500_000))
        for tag in ["script", "style", "noscript", "svg", "nav", "footer", "header", "aside", "form", "template", "iframe", "button", "figure"] {
            body = body.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)\\s*>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        body = body.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)
        let head = between(html, "<title", "</title>") ?? ""
        let title = head.firstIndex(of: ">").map { plain(String(head[head.index(after: $0)...])) } ?? url.host ?? ""
        var lines: [String] = []
        if let regex = try? NSRegularExpression(pattern: "<(p|li|h2|h3|blockquote)\\b[^>]*>([\\s\\S]*?)</\\1\\s*>", options: .caseInsensitive) {
            let text = body as NSString
            for match in regex.matches(in: body, range: NSRange(location: 0, length: text.length)).prefix(600) {
                let line = plain(text.substring(with: match.range(at: 2)))
                if PageDigest.words(in: line).count >= 5 { lines.append(line) }
            }
        }
        return PageContent(title: title, url: url, text: lines.joined(separator: "\n"))
    }

    /// Eén overzicht: per bron de zinnen die het best bij de vraag passen, om de beurt, zonder herhaling.
    static func report(query: String, sources: [Source], points limit: Int = 8) -> Report {
        var perSource: [[Point]] = []
        for (index, source) in sources.enumerated() {
            var page = source.page ?? PageContent(title: source.hit.title, url: source.hit.url, text: "")
            if page.text.isEmpty { page.text = source.hit.snippet }
            let lines0 = PageDigest.answer(query, from: page, count: 6).filter { relevant($0, to: query) }
            // Niets passends op de pagina zelf → het fragment uit de zoekresultaten (als dat wel past).
            let lines = lines0.isEmpty ? [source.hit.snippet].filter { relevant($0, to: query) } : Array(lines0.prefix(3))
            perSource.append(lines.map { Point(text: PageDigest.shorten($0, to: 280), source: index) })
        }
        var merged: [Point] = []
        for round in 0..<3 {
            for list in perSource where round < list.count && merged.count < limit {
                let point = list[round]
                if !merged.contains(where: { similar($0.text, point.text) }) { merged.append(point) }
            }
        }
        return Report(lead: merged.first?.text ?? "", points: Array(merged.dropFirst()), sources: sources)
    }
    /// Past een zin echt bij de vraag: minstens de helft van de vraagwoorden, en zelf geen (kop)vraag.
    static func relevant(_ sentence: String, to query: String) -> Bool {
        guard !sentence.hasSuffix("?"), !sentence.isEmpty else { return false }
        let asked = Set(PageDigest.words(in: query)).subtracting(PageDigest.stopWords)
        guard !asked.isEmpty else { return true }
        return Set(PageDigest.words(in: sentence)).intersection(asked).count * 2 >= asked.count
    }
    /// Zeggen twee zinnen (bijna) hetzelfde? Deel gemeenschappelijke woorden.
    static func similar(_ a: String, _ b: String) -> Bool {
        let x = Set(PageDigest.words(in: a)).subtracting(PageDigest.stopWords), y = Set(PageDigest.words(in: b)).subtracting(PageDigest.stopWords)
        guard !x.isEmpty, !y.isEmpty else { return a == b }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) > 0.7
    }
    /// Alle bronnen samen als context voor het taalmodel op het apparaat.
    static func combined(query: String, sources: [Source], perSource: Int = 1500) -> PageContent {
        let text = sources.enumerated().map { index, s in
            "[\(index + 1)] \(s.hit.title)\n" + String((s.page?.text.isEmpty == false ? s.page!.text : s.hit.snippet).prefix(perSource))
        }.joined(separator: "\n\n")
        return PageContent(title: query, url: nil, text: text)
    }

    // MARK: Hulpjes
    static func between(_ text: String, _ start: String, _ end: String) -> String? {
        guard let a = text.range(of: start, options: .caseInsensitive),
              let b = text.range(of: end, options: .caseInsensitive, range: a.upperBound..<text.endIndex) else { return nil }
        return String(text[a.upperBound..<b.lowerBound])
    }
    static func plain(_ html: String) -> String {
        decode(html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = text
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]{1,6});") {
            for match in regex.matches(in: out, range: NSRange(location: 0, length: (out as NSString).length)).reversed() {
                let ns = out as NSString
                let hex = match.range(at: 1).length > 0
                guard let code = UInt32(ns.substring(with: match.range(at: 2)), radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) else { continue }
                out = ns.replacingCharacters(in: match.range, with: String(Character(scalar)))
            }
        }
        for (name, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&rsquo;", "’"), ("&lsquo;", "‘"),
                              ("&ldquo;", "“"), ("&rdquo;", "”"), ("&ndash;", "–"), ("&mdash;", "—"), ("&hellip;", "…"), ("&eacute;", "é"), ("&euml;", "ë"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: name, with: value)
        }
        return out
    }
}
