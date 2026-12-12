import XCTest
@testable import JoeToep

/// V29.3: Spaces als pagina's naast elkaar (SpacePagerModel) en de lijsten per Space.
@MainActor
final class V29PagerTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var savedSpaces: Data?, savedGroups: Data?
    override func setUp() async throws {
        suite = "v293-" + UUID().uuidString; defaults = UserDefaults(suiteName: suite)!
        let d = UserDefaults.standard
        savedSpaces = d.data(forKey: SpaceStore.key); savedGroups = d.data(forKey: TabGroupStore.key)
        d.removeObject(forKey: SpaceStore.key); d.removeObject(forKey: TabGroupStore.key)
    }
    override func tearDown() async throws {
        let d = UserDefaults.standard
        d.set(savedSpaces, forKey: SpaceStore.key); d.set(savedGroups, forKey: TabGroupStore.key)
        defaults.removePersistentDomain(forName: suite)
    }
    private func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: defaults)) }

    func testDragFollowsFingersAndCommitsWithTheRightStep() {
        let pager = SpacePagerModel(); pager.width = 250
        pager.begin(); XCTAssertTrue(pager.tracking)
        pager.drag(dx: -40, dy: 2); pager.drag(dx: -120, dy: 4)
        XCTAssertEqual(pager.offset, -120, "precies met je vingers mee")
        XCTAssertEqual(pager.side, 1, "de volgende Space ligt rechts klaar")
        var switched: [Int] = []
        XCTAssertEqual(pager.end(velocity: -300) { switched.append($0) }, 1)
        XCTAssertEqual(switched, [1]); XCTAssertEqual(pager.offset, 0); XCTAssertFalse(pager.tracking)
    }
    func testShortSlowSwipeSpringsBack() {
        let pager = SpacePagerModel(); pager.width = 300
        pager.begin(); pager.drag(dx: 30, dy: 0)
        XCTAssertEqual(pager.side, -1, "vorige Space links")
        var switched: [Int] = []
        XCTAssertEqual(pager.end(velocity: 40) { switched.append($0) }, 0)
        XCTAssertTrue(switched.isEmpty); XCTAssertEqual(pager.offset, 0)
    }
    func testFlickAndSwingBack() {
        let pager = SpacePagerModel(); pager.width = 300
        pager.begin(); pager.drag(dx: -30, dy: 0)
        XCTAssertEqual(pager.end(velocity: -1400) { _ in }, 1, "kort maar snel = wisselen")
        pager.begin(); pager.drag(dx: -200, dy: 0)
        XCTAssertEqual(pager.end(velocity: 900) { _ in }, 0, "eerst ver, dan terugzwaaien = blijven")
    }
    func testVerticalScrollDoesNotMoveThePages() {
        let pager = SpacePagerModel(); pager.width = 250
        pager.begin()
        for i in 1...20 { pager.add(dx: 0.5, dy: CGFloat(i) * 3) }
        XCTAssertEqual(pager.offset, 0); XCTAssertEqual(pager.side, 0); XCTAssertFalse(pager.isHorizontal)
        var switched = false
        pager.end(velocity: 0) { _ in switched = true }
        XCTAssertFalse(switched)
    }
    func testTrackpadStepsAddUp() {
        let pager = SpacePagerModel(); pager.width = 260
        pager.begin()
        for _ in 0..<10 { pager.add(dx: 9, dy: 0.5) }
        XCTAssertEqual(pager.offset, 90, accuracy: 0.001); XCTAssertTrue(pager.passedThreshold)
        var switched: [Int] = []
        pager.end(velocity: 200) { switched.append($0) }
        XCTAssertEqual(switched, [-1])
    }
    func testNeighbourSpaceListsAreAvailableWithoutSwitching() {
        let ws = workspace()
        let home = ws.activeSpaceID
        ws.addTab(url: URL(string: "https://example.com/home")!)
        guard let music = ws.addSpace(named: "Muziek", switchTo: true) else { return XCTFail("geen Space") }
        ws.addTab(url: URL(string: "https://example.com/music")!)
        ws.switchSpace(to: home)
        XCTAssertEqual(ws.activeSpaceID, home)
        let musicTabs = ws.tabs(space: music.id).compactMap(\.currentURL?.path)
        XCTAssertTrue(musicTabs.contains("/music")); XCTAssertFalse(musicTabs.contains("/home"))
        XCTAssertEqual(ws.tabs(in: nil).map(\.id), ws.tabs(in: nil, space: home).map(\.id), "zelfde als de actieve lijst")
        XCTAssertEqual(ws.visibleGroups.map(\.id), ws.groups(space: home).map(\.id))
        XCTAssertEqual(ws.activeSpaceID, home, "kijken naar de buur wisselt niet")
    }
}
