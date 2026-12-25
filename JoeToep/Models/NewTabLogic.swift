// V28 — Pure logica voor het nieuw-tabblad (alleen Foundation; getest op Linux).
import Foundation

enum NewTabLogic {
    /// Meest bezochte sites: per host geteld, nieuwste URL als bestemming (de startpagina van die site).
    static func topSites(_ history: [URL], limit: Int) -> [URL] {
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:], secure = Set<String>()
        for (i, url) in history.enumerated() {
            guard let scheme = url.scheme, scheme == "http" || scheme == "https", let host = url.host?.lowercased(), !host.isEmpty else { continue }
            // V34.2: de poort hoort bij de site, en een site zonder https (router, eigen server) blijft http: die tegels openden niet.
            let name = host.contains(":") ? "[\(host)]" : host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            let key = name + (url.port.map { ":\($0)" } ?? "")
            if scheme == "https" { secure.insert(key) }
            counts[key, default: 0] += 1
            if firstSeen[key] == nil { firstSeen[key] = i }
        }
        return counts.keys
            .sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : firstSeen[$0]! < firstSeen[$1]! }
            .prefix(max(0, limit))
            .compactMap { URL(string: (secure.contains($0) ? "https://" : "http://") + $0) }
    }
    static func displayHost(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
