import Foundation

/// V34.2 — webadressen: wat je typt herkennen, zoektermen erin zetten en parameters eruit halen. Alleen Foundation.
enum AddressRules {
    /// Zoekterm of naam voor in een adres. Ook & + = / # worden gecodeerd: "Tom & Jerry" zocht anders op "Tom ".
    static func encoded(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    /// Is dit een adres dat je bedoelt te openen, of een zoekterm? nil = zoeken.
    static func direct(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        func page(_ address: String) -> URL? { URL(string: address).flatMap { ($0.host ?? "").isEmpty ? nil : $0 } }
        if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return page(text) }
        let site = text.prefix { !"/?#".contains($0) }, rest = text.dropFirst(site.count)
        if let first = rest.first, first != "/", rest.count < 2 { return nil }   // "node.js?" is een vraag
        let halves = site.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let host = halves.first?.lowercased(), !host.contains("@") else { return nil }   // een mailadres is geen website
        if halves.count > 1 {
            guard halves[1].allSatisfy({ $0.isASCII && $0.isNumber }), let port = Int(halves[1]), (1...65_535).contains(port) else { return nil }
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        // Je eigen computer of een kastje in huis heeft vrijwel nooit https.
        let numbers = labels.compactMap { UInt8($0) }
        if host == "localhost" || (labels.count == 4 && numbers.count == 4) { return page("http://" + text) }
        guard labels.count > 1, !labels.contains(where: \.isEmpty), let end = labels.last,
              end.hasPrefix("xn--") || (end.count >= 2 && end.allSatisfy(\.isLetter)) else { return nil }
        return page("https://" + text)
    }

    /// Haalt parameters weg en laat de rest van het adres letterlijk staan. `queryItems` codeert alles opnieuw: %2B werd +
    /// (een spatie) en %2F een schuine streep, waardoor ondertekende links niet meer werkten.
    static func removing(from url: URL, _ drop: (String) -> Bool) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let query = parts.percentEncodedQuery, !query.isEmpty else { return url }
        let all = query.split(separator: "&", omittingEmptySubsequences: false)
        let kept = all.filter { item in
            let name = String(item.prefix { $0 != "=" })
            return !drop(name.removingPercentEncoding ?? name)
        }
        guard kept.count != all.count else { return url }
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        return parts.url ?? url
    }
}
