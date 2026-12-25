import Foundation

/// V34.2 — webadressen: wat je typt herkennen, zoektermen erin zetten en parameters eruit halen. Alleen Foundation.
enum AddressRules {
    /// Zoekterm of naam voor in een adres. Ook & + = / # worden gecodeerd: "Tom & Jerry" zocht anders op "Tom ".
    static func encoded(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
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
