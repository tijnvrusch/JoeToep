import WebKit

/// V17 — wist cookies, cache en alle andere websitegegevens van JoeToep.
/// `WKWebsiteDataStore.default()` is de gedeelde opslag van alle normale tabs.
/// `allWebsiteDataTypes()` = cookies, cache, localStorage, IndexedDB, service workers, …
extension SpaceProfiles {
    /// V31: Space verwijderd → zijn profiel vergeten en de opslag wissen (zodra geen tab hem meer gebruikt).
    @MainActor static func forget(_ space: UUID) {
        guard has(space) else { return }
        set(space, false)
        WKWebsiteDataStore(forIdentifier: space).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }
}
@MainActor
enum PrivacyCleaner {
    /// Wist alles sinds 1 januari 1970 (dus: alles) en roept daarna `done` aan.
    static func clearAll(done: @escaping () -> Void = {}) {
        // V31: ook de eigen profielen van Spaces (V30.2) — die werden overgeslagen, dus je bleef daar ingelogd.
        let stores = [WKWebsiteDataStore.default()] + SpaceProfiles.ids().compactMap(UUID.init).map { WKWebsiteDataStore(forIdentifier: $0) }
        TabPreviewDisk.prune(keeping: [])   // V34: ook de bewaarde tabplaatjes
        UserDefaults.standard.removeObject(forKey: "siteZoomV192")   // V34.2: hier staan namen van bezochte sites in
        let group = DispatchGroup()
        for store in stores {
            group.enter()
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { group.leave() }
        }
        group.notify(queue: .main) { done() }
    }
    /// "Wissen bij afsluiten": tijdens het afsluiten kunnen we niet op WebKit wachten (de app zou
    /// dan bevriezen). Daarom zetten we bij afsluiten een vlag, en wissen we bij de VOLGENDE start,
    /// voordat er een pagina laadt. Resultaat is hetzelfde: bij het openen is alles schoon.
    static func markForClearingOnQuit() {
        guard UserDefaults.standard.bool(forKey: "clearDataOnQuitV17") else { return }
        UserDefaults.standard.set(true, forKey: "pendingClearV17")
    }
    /// Bij het starten van de app: stond de vlag? Dan nu alles wissen en de vlag weghalen.
    static func clearPendingAtLaunch() {
        guard UserDefaults.standard.bool(forKey: "pendingClearV17") else { return }
        UserDefaults.standard.removeObject(forKey: "pendingClearV17")
        clearAll()
    }
}
