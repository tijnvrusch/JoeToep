import XCTest
@testable import JoeToep

/// V34.2 — bibliotheek, instellingen, adressen en sync-berichten. Schrijft alleen in een losse suite.
@MainActor
final class V342StorageTests: XCTestCase {
    typealias Dice = V34FuzzTests.Dice
    private var suite = "", store: UserDefaults!
    override func setUp() { suite = "v342s-" + UUID().uuidString; store = UserDefaults(suiteName: suite)! }
    override func tearDown() { store.removePersistentDomain(forName: suite) }
    private func put(_ json: String, _ key: String, _ d: UserDefaults? = nil) { (d ?? store).set(Data(json.utf8), forKey: key) }
    private func url(_ s: String) -> URL { URL(string: s)! }
    private let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222"

    // MARK: 1 — één kapot onderdeel sleept de rest niet mee
    func testOneBrokenItemKeepsBookmarksAndHistory() {
        put(#"[{"id":"\#(a)","title":"NOS","url":"https://nos.nl/","date":1},{"id":"\#(b)","title":"kapot","url":"","date":2}]"#, "bookmarksV15")
        put(#"[{"id":"\#(b)","title":5,"url":"https://x.nl","date":1},{"id":"\#(a)","title":"NOS","url":"https://nos.nl/","date":1}]"#, "historyV15")
        let library = BrowserLibrary(defaults: store)
        XCTAssertEqual(library.bookmarks.map(\.title), ["NOS"]); XCTAssertEqual(library.history.map(\.title), ["NOS"])
    }

    // MARK: 2 — bewaren gebeurt op tijd, en niet vaker dan nodig
    func testLibraryWritesOnlyWhatChanged() async {
        put(#"[{"id":"\#(a)","title":"NOS","url":"https://nos.nl/","date":1}]"#, "bookmarksV15")
        let library = BrowserLibrary(defaults: store), old = store.data(forKey: "bookmarksV15")
        library.flush(); XCTAssertEqual(store.data(forKey: "bookmarksV15"), old); XCTAssertNil(store.data(forKey: "historyV15"), "niets veranderd, niets geschreven")
        for n in 0..<50 { library.recordVisit(title: "\(n)", url: url("https://x.nl/\(n)")) }
        XCTAssertNil(store.data(forKey: "historyV15"), "vijftig pagina's achter elkaar is één keer schrijven")
        library.flush(); XCTAssertEqual(BrowserLibrary(defaults: store).history.count, 50)
        library.clearHistory(); library.flush(); XCTAssertEqual(BrowserLibrary(defaults: store).history.count, 0)
        library.recordVisit(title: "later", url: url("https://x.nl/later"))
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(BrowserLibrary(defaults: store).history.map(\.title), ["later"], "en anders vanzelf")
    }

    // MARK: 3 — een bladwijzer is precies de pagina die je bewaarde
    func testBookmarksKeepTheirWholeAddress() {
        let library = BrowserLibrary(defaults: store)
        for raw in ["https://forum.nl/viewtopic.php?f=5&t=123", "https://www.google.com/search?q=otters&start=10", "https://x.nl/?feature=kaart&si=4", "https://x.nl/?sig=a%2Bb%2Fc%3D%3D"] {
            library.toggleBookmark(title: raw, url: url(raw))
            XCTAssertEqual(library.bookmarks.first?.url.absoluteString, raw); XCTAssertTrue(library.isBookmarked(url(raw)))
        }
        XCTAssertFalse(library.isBookmarked(url("https://forum.nl/viewtopic.php?f=5&t=124")), "een ander onderwerp op hetzelfde forum")
        // YouTube: dezelfde video, waar je ook was.
        library.toggleBookmark(title: "Video", url: url("https://www.youtube.com/watch?v=aqz-KE-bpKQ&t=95s&pp=abc"))
        XCTAssertEqual(library.bookmarks.first?.url.absoluteString, "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        XCTAssertTrue(library.isBookmarked(url("https://www.youtube.com/watch?v=aqz-KE-bpKQ&t=3s")))
    }
    /// Tot V34.1 werd elk adres bij het bewaren opnieuw gecodeerd (%2F → /). Die bladwijzers blijven herkend.
    func testOldBookmarksAreStillRecognised() {
        put(#"[{"id":"\#(a)","title":"Oud","url":"https://x.nl/?u=https://y.nl/a+b","date":1}]"#, "bookmarksV15")
        XCTAssertTrue(BrowserLibrary(defaults: store).isBookmarked(url("https://x.nl/?u=https%3A%2F%2Fy.nl%2Fa%2Bb")))
    }

    // MARK: 4 — sync kent het verschil tussen twee pagina's van dezelfde site
    func testSyncSeesDifferentPagesOnOtherSites() {
        for (x, y) in [("https://a.nl/?v=1", "https://b.nl/?v=1"), ("https://a.nl/x?v=1&p=2", "https://a.nl/x?v=1&p=3"),
                       ("https://forum.nl/viewtopic.php?t=5", "https://forum.nl/viewtopic.php?t=6"), ("https://a.nl/?app=mail", "https://a.nl/?app=agenda")] {
            XCTAssertFalse(SyncDiff.sameDestination(url(x), url(y)), "\(x) is niet \(y)")
        }
        for (x, y) in [("https://m.youtube.com/watch?v=abc&t=5s", "https://www.youtube.com/watch?v=abc&pp=1"), ("https://a.nl/x/", "https://a.nl/x"),
                       ("https://vimeo.com/1?t=12s", "https://vimeo.com/1"), ("https://a.nl/?q=1&fbclid=2", "https://a.nl/?q=1"), ("https://a.nl/?b=1&a=2", "https://a.nl/?a=2&b=1")] {
            XCTAssertTrue(SyncDiff.sameDestination(url(x), url(y)), "\(x) is \(y)")
        }
    }
    func testSyncSendsTheAddressAsItIs() {
        for raw in ["https://a.nl/?app=mail&feature=x&si=1", "https://a.nl/?sig=a%2Bb%2Fc%3D%3D", "https://a.nl/?a=1&&b"] {
            XCTAssertEqual(SyncTab(id: UUID(), url: url(raw)).url?.absoluteString, raw)
        }
        XCTAssertEqual(SyncTab(id: UUID(), url: url("https://m.youtube.com/watch?v=abc&pp=x&app=desktop")).url?.absoluteString, "https://www.youtube.com/watch?v=abc")
    }

    // MARK: 5 — zoeken op precies wat je typt
    func testEverySearchKeepsTheWholeQuestion() {
        for text in ["Tom & Jerry", "c++", "50% korting", "a=b#c?d", "AC/DC", "日本語 😀", "1+1"] {
            for engine in SearchEngine.allCases {
                let items = URLComponents(url: engine.url(for: text)!, resolvingAgainstBaseURL: false)!.percentEncodedQuery!
                XCTAssertEqual(form(items).first { ["q", "query", "search_query"].contains($0.0) }?.1, text, engine.title)
            }
            for platform in MediaPlatform.allCases {
                let u = platform.url(for: text, webEngine: .google)!
                let found = u.query == nil ? u.path(percentEncoded: true).split(separator: "/").last.map { String($0).removingPercentEncoding! }
                    : form(URLComponents(url: u, resolvingAgainstBaseURL: false)!.percentEncodedQuery!).first?.1
                XCTAssertEqual(found, text, platform.title)
            }
        }
    }
    /// Zoals een server een formulier leest: + is een spatie.
    private func form(_ query: String) -> [(String, String)] {
        query.split(separator: "&").map { part in
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "?" }
            return (kv[0], kv.count > 1 ? kv[1] : "")
        }
    }

    // MARK: 6 — adres of zoekterm
    func testTypedAddressesOpenAndOtherTextIsSearched() {
        for (typed, opens) in [("nos.nl", "https://nos.nl"), ("https://nos.nl/a b".replacingOccurrences(of: " ", with: "%20"), "https://nos.nl/a%20b"), ("localhost:3000", "http://localhost:3000"),
                               ("localhost", "http://localhost"), ("192.168.1.1", "http://192.168.1.1"), ("192.168.1.1:8080/admin", "http://192.168.1.1:8080/admin"),
                               ("example.com:8443/x", "https://example.com:8443/x"), ("example.com?q=1", "https://example.com?q=1"), ("example.com#kop", "https://example.com#kop"),
                               ("https://nos.nl\n", "https://nos.nl"), ("münchen.de", "https://xn--mnchen-3ya.de"), ("xn--mnchen-3ya.xn--p1ai", "https://xn--mnchen-3ya.xn--p1ai"), ("http://localhost:3000/a", "http://localhost:3000/a")] {
            XCTAssertEqual(MediaPlatform.directURL(typed)?.absoluteString, opens, typed)
        }
        for text in ["", " ", "otters", "wat is nos.nl", "tijn@example.com", "3.14", "1.2.3", "999.1.1.1", "node.js?", "javascript:alert(1)", "javascript:a.bc", "data:text/html,x.com", "file:///etc/passwd",
                     "a..com", ".com", "foo:80", "nos.nl:99999", "nos.nl:x", "https://", "http:///x", "mailto:a@b.nl", "👍", "10:30", "regel een.\nregel.twee"] {
            XCTAssertNil(MediaPlatform.directURL(text), text)
        }
        var d = Dice(state: 342)
        let bits = ["a", ".", "..", ":", "/", "?", "#", "@", "%", "%2", "[", "]", "::1", "80", "99999", "nl", "com", "localhost", "127.0.0.1", "é", "日", "👩‍👩‍👧", " ", "\n", "\0", "\u{202E}", "http://", "https://", "javascript:", "data:", "xn--", "\\", "&", "="]
        for i in 0..<20_000 {
            let text = (0..<(1 + d.below(8))).map { _ in bits[d.below(bits.count)] }.joined()
            if let u = MediaPlatform.directURL(text) { XCTAssertTrue(["http", "https"].contains(u.scheme?.lowercased() ?? "") && !(u.host ?? "").isEmpty, "begingetal 342, nr. \(i): \(text.debugDescription) → \(u)") }
            for p in MediaPlatform.allCases { _ = p.url(for: text, webEngine: .google) }
        }
        XCTAssertNotNil(MediaPlatform.youtube.url(for: String(repeating: "lang ", count: 20_000), webEngine: .youtube))
    }

    // MARK: 7 — een kapot bericht van een ander apparaat
    private func snapshot(_ tabs: String, version: String = "1", more: String = "") -> SyncSnapshot? {
        let json = #"{"snapshot":{"_0":{"version":\#(version),"origin":"ver-weg","originName":"iPhone","tabs":[\#(tabs)],"selectedID":"\#(a)","sentAt":0\#(more)}}}"#
        guard case .snapshot(let s)? = SyncMessage.decode(Data(json.utf8)) else { return nil }
        return s
    }
    func testNormalMessageStillArrives() throws {
        let s = try XCTUnwrap(snapshot(#"{"id":"\#(a)","url":"https://nos.nl/","pinned":false,"time":12.5,"duration":60,"active":5}"#, more: #","closed":{"\#(b)":3},"playStamp":7,"handoffID":"\#(a)","handoffTime":3"#))
        XCTAssertEqual(s.tabs.map(\.time), [12.5]); XCTAssertEqual(s.tabs.first?.duration, 60); XCTAssertEqual(s.tabs.first?.active, 5)
        XCTAssertEqual(s.closed, [b: 3]); XCTAssertEqual(s.playStamp, 7); XCTAssertEqual(s.handoffTime, 3)
    }
    func testSameTabTwiceInOneMessage() {
        let tab = #"{"id":"\#(a)","url":"https://nos.nl/","pinned":false}"#
        XCTAssertEqual(snapshot(tab + "," + tab)?.tabs.count, 1)
        let one = SyncTab(id: UUID(uuidString: a)!, url: url("https://nos.nl/"))
        XCTAssertEqual(SyncDiff.plan(local: [], remote: [one, one]).add.count, 1)
    }
    func testHugeVersionDoesNotStopTheClock() {
        var ledger = SyncLedger(deviceID: "hier"); let id = UUID()
        if let s = snapshot("", version: "18446744073709551615") { _ = ledger.receive(s) }
        XCTAssertNotNil(ledger.makeLocal(name: "Mac", tabs: [SyncTab(id: id, url: nil)], selectedID: id, playingID: nil))
        XCTAssertGreaterThan(ledger.stamp(), 0)
        XCTAssertNil(snapshot("", more: #","playStamp":18446744073709551615"#)?.playStamp, "anders wint dat apparaat voor altijd")
    }
    func testImpossibleTimesFromAnotherDevice() {
        let s = snapshot(#"{"id":"\#(a)","url":"https://www.youtube.com/watch?v=aqz-KE-bpKQ","title":"x","pinned":false,"time":1e300,"duration":-5,"active":1e300}"#, more: #","handoffID":"\#(a)","handoffTime":1e300"#)
        XCTAssertNotNil(s); XCTAssertNil(s?.tabs.first?.time); XCTAssertNil(s?.tabs.first?.duration); XCTAssertNil(s?.tabs.first?.active); XCTAssertNil(s?.handoffTime)
        for kind in ["rate", "seek"] {
            guard case .command(let c)? = SyncMessage.decode(Data(#"{"command":{"_0":{"kind":"\#(kind)","target":"x","value":1e300}}}"#.utf8)) else { return XCTFail(kind) }
            XCTAssertNil(c.value)
        }
        guard case .spotifyCommand(_, _, let volume, _)? = SyncMessage.decode(Data(#"{"spotifyCommand":{"target":"x","action":"setVolume","value":1e300}}"#.utf8)) else { return XCTFail("spotify") }
        XCTAssertNil(volume)
        XCTAssertNil(snapshot((0..<2001).map { _ in #"{"id":"\#(UUID().uuidString)","pinned":false}"# }.joined(separator: ",")), "duizenden tabs")
        XCTAssertNil(SyncMessage.decode(Data(count: 1000))); XCTAssertNil(SyncMessage.decode(Data()))
    }

    // MARK: 8 — een onmogelijke tijd laat de app niet crashen, ook niet bij elke start opnieuw
    func testImpossibleTimesNeverCrash() {
        for t in [1e300, -1e300, .infinity, -.infinity, .nan, 9.3e18] as [Double] {
            XCTAssertNotNil(WebSession.url(url("https://www.youtube.com/watch?v=aqz-KE-bpKQ"), at: t).host)
            _ = watchClock(t)
        }
        put(#"{"selectedID":"\#(a)","tabs":[{"id":"\#(a)","url":"https://www.youtube.com/watch?v=aqz-KE-bpKQ","time":1e300,"playing":true}]}"#, "browserTabsV10")
        let back = TabSessionStore(defaults: store).restore()
        XCTAssertEqual(back?.tabs.count, 1); XCTAssertNil(back?.tabs.first?.time)
        // Zo'n tijd in één tab hield eerst het bewaren van álle tabs tegen.
        let id = UUID(), keeper = TabSessionStore(defaults: store)
        keeper.save(SavedTabSession(tabs: [SavedBrowserTab(id: id, url: url("https://nos.nl/"), time: .nan)], selectedID: id), window: UUID())
        XCTAssertEqual(TabSessionStore(defaults: store).restore()?.selectedID, id)
    }

    // MARK: 9 — de klok van het andere apparaat loopt voor
    func testPositionNeverRunsBackwards() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), ahead = now.addingTimeInterval(90)
        XCTAssertEqual(WidgetDevice(id: "m", name: "Mac", kind: "mac", isThisDevice: false, playing: true, time: 60, updated: ahead).livePosition(at: now), 60)
        XCTAssertEqual(WatchDeviceState(id: "m", name: "Mac", kind: "mac", isPhone: false, connected: true, playing: true, time: 60, updated: ahead).livePosition(at: now), 60)
        var s = SpotifyState(); s.playing = true; s.position = 60; s.duration = 200; s.updated = ahead
        XCTAssertEqual(s.livePosition(at: now), 60); s.updated = now.addingTimeInterval(-5); XCTAssertEqual(s.livePosition(at: now), 65)
    }

    // MARK: 10 — elke instelling wordt bewaard en teruggelezen
    /// Alle instellingen met hun waarde als tekst, rechtstreeks uit het object (een nieuwe instelling doet dus vanzelf mee).
    private func values(_ s: AppSettings) -> [String: String] {
        var all: [String: String] = [:]
        for child in Mirror(reflecting: s).children {
            guard let name = child.label, name.hasPrefix("_"), let storage = Mirror(reflecting: child.value).children.first(where: { $0.label == "storage" })?.value else { continue }
            // Een Dictionary drukt zijn inhoud elke keer in een andere volgorde af.
            all[String(name.dropFirst())] = String(String(describing: storage).sorted())
        }
        return all
    }
    func testEverySettingIsSavedAndReadBack() throws {
        for k in ["redesignAppliedV19", "layoutAppliedV192", "animationsBackOnV31"] { store.set(true, forKey: k) }
        AppSettings(defaults: store).resetPreferences()   // schrijft elke instelling weg
        AppSettings(defaults: store).acceptServiceNotice()
        let base = values(AppSettings(defaults: store)), saved = store.persistentDomain(forName: suite)!
        XCTAssertGreaterThan(base.count, 100); XCTAssertFalse(base.values.contains { $0.contains("publisher") }, "de waarden zijn te lezen")
        let words = [PlaybackQualityPreference.allCases.map(\.rawValue), MacFullscreenMode.allCases.map(\.rawValue), StartPage.allCases.map(\.rawValue), SitePresentation.allCases.map(\.rawValue),
                     VideoFit.allCases.map(\.rawValue), PinchMode.allCases.map(\.rawValue), ToolbarDensity.allCases.map(\.rawValue), ThemeStyle.allCases.map(\.rawValue), AccentChoice.allCases.map(\.rawValue),
                     IconVariant.allCases.map(\.rawValue), IconWeightChoice.allCases.map(\.rawValue), IconRendering.allCases.map(\.rawValue), AnimationStyle.allCases.map(\.rawValue), TabShape.allCases.map(\.rawValue),
                     TabCloseButtons.allCases.map(\.rawValue), TabTextSize.allCases.map(\.rawValue), CookieBannerMode.allCases.map(\.rawValue), TabSummaryLength.allCases.map(\.rawValue), SearchEngine.allCases.map(\.rawValue),
                     PiPReturnTarget.allCases.map(\.rawValue), VisualizerStyle.allCases.map(\.rawValue), AdBlockLevel.allCases.map(\.rawValue)].flatMap { $0 }
        var sponsor = SponsorBlockSettings(); sponsor.noticeSeconds = 9
        var visual = VisualizerConfig(); visual.bars = 99
        let blobs = try [JSONEncoder().encode(sponsor), JSONEncoder().encode(visual), JSONEncoder().encode(["tabs": AnimationProfile(style: .off, speed: 3)])]
        let junk: [Any] = ["bestaat niet", -1e300, 1e300, Data([0xFF, 0x00]), ["x"], ["a": 1], Date()]
        var found = Set<String>()
        for (key, value) in saved where !["redesignAppliedV19", "layoutAppliedV192", "animationsBackOnV31"].contains(key) {
            defer { store.set(value, forKey: key) }
            let other: [Any]
            if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { other = [!(value as! Bool)] }
            else if value is NSNumber { other = [1.1, 0.9, 0.2, 24] } else if value is String { other = words + ["#123456"] } else { other = blobs }
            var changed = Set<String>()
            for next in other {
                store.set(next, forKey: key)
                let now = values(AppSettings(defaults: store))
                changed = Set(now.filter { base[$0.key] != $0.value }.keys)
                if changed.count == 1 { break }
            }
            XCTAssertEqual(changed.count, 1, "\(key) wordt bewaard maar niet (goed) teruggelezen: \(changed)")
            found.formUnion(changed)
            // Verkeerd type, onbekende keuze of buiten bereik: starten lukt altijd en andere instellingen blijven zoals ze waren.
            for bad in junk {
                store.set(bad, forKey: key)
                let settings = AppSettings(defaults: store), now = values(settings)
                XCTAssertLessThanOrEqual(now.filter { base[$0.key] != $0.value }.count, 1, key); _ = settings.snapshot
            }
        }
        XCTAssertEqual(Set(base.keys).subtracting(found), [], "deze instellingen zijn na een herstart weg")
    }

    // MARK: 14 — oude gegevens blijven leesbaar
    func testOldestWidgetAndWatchDataStillReads() throws {
        // V21, zoals het toen op schijf stond.
        let widget = #"{"updated":0,"thisDeviceID":"m","thisDeviceName":"Mac","devices":[{"id":"m","name":"Mac","kind":"mac","isThisDevice":true,"playing":true,"title":"Vidéo 日本","url":"https://www.youtube.com/watch?v=abc","time":5,"tabCount":1,"tabs":[{"title":"x","url":"https://nos.nl/"}]}],"spotify":{"deviceID":"m","deviceName":"Mac","playing":true,"track":"t","artist":"a","position":1,"duration":2,"updated":0},"favourites":[],"history":[],"continueWatching":[],"connectedPeers":[]}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        let snap = try decoder.decode(WidgetSnapshot.self, from: Data(widget.utf8))
        XCTAssertEqual(snap.nowPlaying?.title, "Vidéo 日本"); XCTAssertEqual(snap.spotify?.track, "t"); XCTAssertNil(snap.spotify?.volume)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder.decode(WidgetSnapshot.self, from: encoder.encode(snap)), snap)
        // V22
        let watch = #"{"devices":[{"id":"p","name":"iPhone","kind":"iphone","isPhone":true,"connected":true,"playing":false,"updated":0}],"phoneID":"p","updated":0}"#
        let state = try XCTUnwrap(WatchState.decode(Data(watch.utf8)))
        XCTAssertEqual(state.devices.map(\.id), ["p"]); XCTAssertEqual(try WatchState.decode(XCTUnwrap(state.encoded())), state)
        for broken in ["", "[]", "{", #"{"devices":5}"#] { XCTAssertNil(WatchState.decode(Data(broken.utf8))) }
    }
    /// Een bericht van een versie vóór V22.2 (zonder grafstenen, tijden en stempel) komt gewoon binnen.
    func testMessageFromAnOldVersion() throws {
        let s = try XCTUnwrap(snapshot(#"{"id":"\#(a)","url":"https://nos.nl/","pinned":false}"#))
        XCTAssertEqual(s.tabs.count, 1); XCTAssertNil(s.closed); XCTAssertNil(s.playStamp)
        XCTAssertFalse(SyncRules.blocks(s.tabs[0], local: [:], remote: s.closed)); XCTAssertTrue(SyncRules.remotePlayWins(remote: s.playStamp, local: 9))
    }

    // MARK: 15 — korte tabtitels: onzichtbare tekens zijn geen woord
    func testShortTitlesSkipInvisibleWords() {
        XCTAssertEqual(TabTitleSummarizer.heuristicSummary("❤️ Amsterdam by night walking tour", maxWords: 2), "Amsterdam night")
        XCTAssertEqual(TabTitleSummarizer.heuristicSummary("👨‍👩‍👧 Lange familiereis door heel Noord Holland", maxWords: 2), "Lange familiereis")
        XCTAssertEqual(TabTitleSummarizer.heuristicSummary("می‌خواهم این ویدیو را ببینم", maxWords: 2), "می‌خواهم این", "een onzichtbaar teken ín een woord blijft")
        var d = Dice(state: 3425)
        let bits = ["❤️", "👨‍👩‍👧", "1️⃣", "🇳🇱", "\u{200B}", "\u{202E}", "\u{FE0F}", "e\u{301}", "עברית", "عربي", "日本", "the", "live", " ", " ", " ", " - ", " | ", ": ", "#x", "(a)", "[", "\n", "\0", "woord"]
        for i in 0..<5000 {
            let title = (0..<(1 + d.below(14))).map { _ in bits[d.below(bits.count)] }.joined(), n = [2, 4, 6, 9][d.below(4)]
            let short = TabTitleSummarizer.heuristicSummary(title, maxWords: n)
            XCTAssertFalse(short.isEmpty, "begingetal 3425, nr. \(i)")
            if short != title { XCTAssertLessThanOrEqual(short.split(separator: " ").count, n, "begingetal 3425, nr. \(i): \(title.debugDescription)") }
        }
    }
}

// MARK: - Met echte vensters
/// V34.2 — wat de werkruimte zelf nodig heeft. Gebruikt de opslag van de testapp (eigen bundel-id) en zet die terug.
@MainActor
final class V342WorkspaceTests: XCTestCase {
    typealias Dice = V34FuzzTests.Dice
    private var suite = "", store: UserDefaults!
    private let touched = ["bookmarksV15", "historyV15", "tabGroupsV21", "fileDownloadsV29", "closedSyncIDsV22"]
    private var before: [String: Any] = [:], owner: BrowserWorkspace?
    override func setUp() async throws {
        suite = "v342w-" + UUID().uuidString; store = UserDefaults(suiteName: suite)!
        for k in touched { before[k] = UserDefaults.standard.object(forKey: k) }
        owner = TabSyncService.shared.owner
    }
    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        for k in touched { UserDefaults.standard.set(before[k], forKey: k) }
        TabSyncService.shared.owner = owner
    }
    private func put(_ json: String, _ key: String) { UserDefaults.standard.set(Data(json.utf8), forKey: key) }
    private func url(_ s: String) -> URL { URL(string: s)! }
    private let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222"

    /// De testapp heeft dezelfde App Group als de echte app: daar mag hij nooit bij.
    func testSharedWidgetFolderStaysClosedDuringTests() { XCTAssertNil(WidgetShared.container); XCTAssertNil(WidgetShared.defaults) }

    // MARK: 11 — één kapot onderdeel, bij tabgroepen en downloads
    func testOneBrokenItemKeepsGroupsAndDownloads() throws {
        put(#"[{"id":"\#(a)","name":"Werk","color":"blue","collapsed":false},{"id":"\#(b)"}]"#, "tabGroupsV21")
        XCTAssertEqual(TabGroupStore.load().map(\.name), ["Werk"])
        put(#"[{"id":"\#(a)","name":"a.pdf","path":"/x/a.pdf","state":"done","progress":1,"bytes":3,"date":1},{"id":"\#(b)","name":"b.pdf","path":"/x/b.pdf","state":"nieuw","progress":1,"bytes":3,"date":1}]"#, "fileDownloadsV29")
        XCTAssertEqual(FileDownloads().items.map(\.name), ["a.pdf"])

        let index = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Downloads/index.json")
        let old = try? Data(contentsOf: index)
        defer { if let old { try? old.write(to: index) } else { try? FileManager.default.removeItem(at: index) } }
        try FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        var item = DownloadItem(title: "Goed", pageURL: nil, sourceURL: url("https://x.nl/a.mp4"), format: .videoOriginal); item.state = .failed
        var list = try JSONSerialization.jsonObject(with: JSONEncoder().encode([item, item])) as! [[String: Any]]
        list[1]["format"] = "uit een nieuwere versie"
        try JSONSerialization.data(withJSONObject: list).write(to: index)
        XCTAssertEqual(DownloadManager().items.map(\.title), ["Goed"])
    }

    // MARK: 12 — bladwijzers en geschiedenis staan vast voordat de app stopt
    func testLibraryIsSavedWhenTheAppGoesAway() {
        let library = BrowserLibrary.shared, page = url("https://v342.example/\(suite)")
        library.toggleBookmark(title: "Net toegevoegd", url: page)
        defer { library.toggleBookmark(title: "", url: page); BrowserWorkspace.flushAllPendingPersists() }
        BrowserWorkspace.flushAllPendingPersists()   // wat JoeToepApp doet bij afsluiten en naar de achtergrond
        XCTAssertTrue(BrowserLibrary(defaults: .standard).isBookmarked(page))
    }

    // MARK: 13 — dezelfde tab twee keer in één momentopname
    func testSameTabTwiceDoesNotCrash() {
        let tab = SyncTab(id: UUID(uuidString: a)!, url: url("https://nos.nl/")), ws = BrowserWorkspace(store: TabSessionStore(defaults: store))
        ws.applyRemote(SyncSnapshot(version: 1, origin: "ver-weg", originName: "iPhone", tabs: [tab, tab], selectedID: tab.id), merge: true)
        XCTAssertEqual(ws.tabs.filter { $0.id == tab.id }.count, 1)
    }

    // MARK: 16 — twee en drie apparaten door elkaar: aan het eind overal hetzelfde
    /// Eén apparaat: een echte werkruimte met een eigen teller, eigen grafstenen en een eigen klok.
    @MainActor private final class Device {
        let name: String, ws: BrowserWorkspace, clock: Double, old: Bool
        var ledger: SyncLedger, stones: [String: Double] = [:], met = Set<String>(), online = true, inbox: [SyncSnapshot] = []
        init(_ name: String, _ store: UserDefaults, clock: Double, old: Bool) {
            self.name = name; self.clock = clock; self.old = old; ledger = SyncLedger(deviceID: name); ws = BrowserWorkspace(store: TabSessionStore(defaults: store))
        }
        var list: [BrowserTab] { ws.tabs.filter { !$0.isPrivate } }
    }
    private var sent = 0, secrets = Set<UUID>()
    /// Tijden in een bericht zijn van de klok van de afzender.
    private static func shifted(_ s: SyncSnapshot, by seconds: Double) -> SyncSnapshot {
        var s = s; s.tabs = s.tabs.map { var t = $0; t.active = t.active.map { $0 + seconds }; return t }
        s.closed = s.closed?.mapValues { $0 + seconds }; s.sentAt += seconds; return s
    }
    /// Voert iets uit op één apparaat en verstuurt wat de werkruimte daarna zelf wil versturen.
    private func on(_ d: Device, _ all: [Device], _ work: () -> Void) async {
        let service = TabSyncService.shared, marker = UUID()
        service.owner = d.ws
        service.publish(tabs: [SyncTab(id: marker, url: nil)], selectedID: marker, playingID: nil, force: true)
        UserDefaults.standard.set(d.stones, forKey: "closedSyncIDsV22")
        work()
        await withCheckedContinuation { done in DispatchQueue.main.async { DispatchQueue.main.async { done.resume() } } }   // publishSync bundelt per beurt
        d.stones = UserDefaults.standard.dictionary(forKey: "closedSyncIDsV22") as? [String: Double] ?? [:]
        guard let made = service.ledger.current, made.selectedID != marker,
              let out = d.ledger.makeLocal(name: d.name, tabs: d.old ? made.tabs.map { var t = $0; t.active = nil; return t } : made.tabs, selectedID: made.selectedID, playingID: nil,
                                           closed: d.old ? nil : made.closed, now: Date().addingTimeInterval(d.clock)) else { return }
        send(out, from: d, to: all)
    }
    private func send(_ s: SyncSnapshot, from d: Device, to all: [Device]) {
        guard d.online else { return }
        sent += 1; XCTAssertTrue(secrets.isDisjoint(with: s.tabs.map(\.id)), "privétab verstuurd")
        guard case .snapshot(let wire)? = SyncMessage.snapshot(Self.shifted(s, by: d.clock)).encoded().flatMap(SyncMessage.decode) else { return XCTFail("bericht niet leesbaar") }
        for other in all where other !== d && other.online { other.inbox.append(Self.shifted(wire, by: -other.clock)) }
    }
    /// Zoals TabSyncService.handle.
    private func receive(_ s: SyncSnapshot, _ d: Device, _ all: [Device]) async {
        if s.origin == d.name {
            let ahead = s.version > (d.ledger.current?.version ?? 0); _ = d.ledger.receive(s)
            if ahead { await on(d, all) { d.ws.forceRepublish() } }
            return
        }
        if let news = d.ledger.receive(s) {
            let merge = d.met.insert(s.origin).inserted
            await on(d, all) { d.ws.applyRemote(news, merge: merge) }
        } else if d.met.insert(s.origin).inserted { await on(d, all) { d.ws.mergeMissing(from: s) } }
    }
    private func run(seed: UInt64, devices n: Int, clocks: [Double], oldOne: Bool, steps: Int) async {
        var d = Dice(state: seed); sent = 0; secrets = []
        let why = "begingetal \(seed), \(n) apparaten"
        let suites = (0..<n).map { "\(suite)-\(seed)-\($0)" }
        let all = (0..<n).map { Device(["mac", "iphone", "ipad"][$0], UserDefaults(suiteName: suites[$0])!, clock: clocks[$0], old: oldOne && $0 == n - 1) }
        defer { for s in suites { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }; TabSyncService.shared.owner = nil }
        var used: [UUID: Date] = [:], closed: [UUID: Date] = [:], page = 0
        for x in all { await on(x, all) { x.ws.addTab(url: self.url("https://start.nl/\(x.name)")) } }
        for _ in 0..<steps {
            let x = all[d.below(n)], list = x.list
            if d.chance(45) {   // iemand doet iets
                let begin = Date()
                await on(x, all) {
                    switch d.below(12) {
                    case 0..<4: page += 1; x.ws.addTab(url: self.url("https://site\(d.below(5)).nl/\(page)?q=%2B"))
                    case 4..<7:
                        guard list.count > 1 else { return }
                        let gone = list[d.below(list.count)]; x.ws.close(gone); if !x.old { closed[gone.id] = Date() }
                    case 7, 8: x.ws.select(list[d.below(list.count)])
                    case 9:
                        page += 1; let t = list[d.below(list.count)]; x.ws.select(t); t.session.restoredURL = self.url("https://nieuw.nl/\(page)"); x.ws.forceRepublish()
                    case 10: if !x.ws.closedTabs.isEmpty { x.ws.reopenClosedTab() }
                    default: x.ws.addTab(url: self.url("https://geheim.nl/"), privateMode: true); self.secrets.insert(x.ws.selectedID); x.ws.select(x.list[0])
                    }
                }
                for t in x.list where t.lastActive >= begin { used[t.id] = t.lastActive }
            } else if d.chance(12) {   // verbinding weg of terug
                x.online.toggle(); x.inbox = []
                for o in all where o !== x { o.met.remove(x.name); x.met.remove(o.name); if x.online, let s = o.ledger.current { x.inbox.append(Self.shifted(s, by: o.clock - x.clock)) } }
                if x.online, let s = x.ledger.current { send(s, from: x, to: all) }
            } else if !x.inbox.isEmpty {   // aankomst: soms dubbel, door elkaar of kwijt
                if d.chance(25) { x.inbox.shuffle(using: &d) }
                let s = x.inbox.removeFirst(); if d.chance(10) { x.inbox.append(s) }
                if !d.chance(8) { await receive(s, x, all) }
            }
        }
        // Iedereen weer verbonden: berichten afmaken en achterblijvers bijwerken, zoals de bevestigingen dat doen.
        for x in all where !x.online { x.online = true; for o in all where o !== x { o.met.remove(x.name); x.met.remove(o.name) } }
        for x in all { if let s = x.ledger.current { send(s, from: x, to: all) } }
        sent = 0
        for round in 0..<200 {
            var busy = false
            for x in all { while !x.inbox.isEmpty { busy = true; await receive(x.inbox.removeFirst(), x, all); if sent > 400 { return XCTFail("\(why): blijft heen en weer sturen") } } }
            for x in all { for o in all where (o.ledger.current?.version ?? 0) < (x.ledger.current?.version ?? 0) { busy = true; o.inbox.append(Self.shifted(x.ledger.current!, by: x.clock - o.clock)) } }
            if !busy { break }; if round == 199 { return XCTFail("\(why): komt niet tot rust") }
        }
        for x in all.dropFirst() {
            XCTAssertEqual(Set(x.list.map(\.id)), Set(all[0].list.map(\.id)), "\(why): \(x.name) heeft andere tabs dan \(all[0].name)")
            XCTAssertEqual(x.ledger.current?.tabs.map(\.url), all[0].ledger.current?.tabs.map(\.url), "\(why): andere pagina's")
        }
        // Loopt een klok minuten voor, dan kan een net gesloten tab terugkomen ("nieuwste wint"); wel overal hetzelfde. Echte klokken schelen hooguit een tel.
        if clocks.allSatisfy({ $0 == 0 }) { for (id, when) in closed where (used[id] ?? .distantPast) < when { XCTAssertFalse(all.contains { $0.list.contains { $0.id == id } }, "\(why): gesloten tab is terug") } }
        for x in all { XCTAssertFalse(x.list.contains { secrets.contains($0.id) }, why) }
        for x in all { x.ws.windowClosed() }
    }
    func testTwoDevicesEndUpEqual() async { for seed in 0..<25 as Range<UInt64> { await run(seed: seed, devices: 2, clocks: [0, 0], oldOne: false, steps: 70) } }
    func testThreeDevicesEndUpEqual() async { for seed in 100..<120 as Range<UInt64> { await run(seed: seed, devices: 3, clocks: [0, 0, 0], oldOne: false, steps: 90) } }
    func testDevicesWithWrongClocksEndUpEqual() async { for seed in 200..<220 as Range<UInt64> { await run(seed: seed, devices: 3, clocks: [0, 300, -120], oldOne: false, steps: 90) } }
    func testDevicesWithAnOldVersionEndUpEqual() async { for seed in 300..<312 as Range<UInt64> { await run(seed: seed, devices: 3, clocks: [0, 0, 0], oldOne: true, steps: 90) } }
}
