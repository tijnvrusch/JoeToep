// V34.1 — een tab waar geen pagina in staat, legt uit waarom. Voorheen bleef hij zwart: een korte melding en daarna niets meer.
import Foundation

struct PageProblem: Equatable {
    enum Kind: Equatable {
        case filtered(NavigationPolicy.FilterReason)   // tegengehouden door je eigen focusfilter
        case offline
        case failed(String)
        case stopped                                   // V34.3.1: de pagina stond er, maar is door het systeem afgesloten
    }
    let kind: Kind
    let url: URL

    var site: String { url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? url.absoluteString }
    var symbol: String {
        switch kind { case .filtered: "eye.slash"; case .offline: "wifi.slash"; case .failed, .stopped: "exclamationmark.triangle" }
    }
    var title: String {
        switch kind {
        case .filtered(.shorts): "Shorts are hidden"
        case .filtered(.posts): "Posts are hidden"
        case .filtered(.premium): "Premium pages are hidden"
        case .offline: "You’re offline"
        case .failed: "This page didn’t open"
        case .stopped: "This page stopped"
        }
    }
    var message: String {
        switch kind {
        case .filtered: "Your focus filter keeps this link closed. You can still open it here; other tabs stay filtered."
        case .offline: "\(site) opens by itself as soon as the connection returns."
        case let .failed(reason): reason
        case .stopped: "The system closed it, usually because it needed too much memory. If it happens again, close a few other tabs first."
        }
    }
    var action: String { if case .filtered = kind { "Open Anyway" } else { "Try Again" } }
}

extension SettingsSnapshot {
    /// De instellingen van deze tab, zonder de focusfilters die je hier zelf opzij zette ("Open Anyway").
    func allowing(_ reasons: Set<NavigationPolicy.FilterReason>) -> SettingsSnapshot {
        var copy = self
        if reasons.contains(.shorts) { copy.blockShortsNavigation = false }
        if reasons.contains(.posts) { copy.blockPostsNavigation = false }
        if reasons.contains(.premium) { copy.blockPremiumDestinations = false }
        return copy
    }
}
