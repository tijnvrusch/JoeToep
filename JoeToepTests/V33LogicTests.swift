import XCTest
@testable import JoeToep

/// V33 — regels voor slapende tabs, het taakbeheer en overnemen na een alarm (pure logica).
final class V33LogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private func c(_ minutes: Double, _ change: (inout SleepCandidate) -> Void = { _ in }) -> SleepCandidate {
        var x = SleepCandidate(id: UUID(), lastActive: now.addingTimeInterval(-minutes * 60), site: "example.com"); change(&x); return x
    }
    func testOnlyIdleTabsSleepOldestFirst() {
        let old = c(90), older = c(200), fresh = c(5)
        XCTAssertEqual(SleepRules.due([old, fresh, older], delay: .m30, now: now), [older.id, old.id])
        XCTAssertEqual(SleepRules.due([old, older], delay: .off, now: now), [])
    }
    func testProtectedTabsNeverSleep() {
        for change: (inout SleepCandidate) -> Void in [{ $0.visible = true }, { $0.busy = true }, { $0.isPrivate = true }, { $0.asleep = true }, { $0.loaded = false }] {
            let x = c(999, change)
            for p in [MemoryPressure.normal, .warning, .critical] { XCTAssertEqual(SleepRules.due([x], delay: .m5, pressure: p, now: now), []) }
        }
        XCTAssertEqual(SleepRules.due([c(999)], delay: .m5, pressure: .critical, exceptions: ["example.com"], now: now), [])
    }
    func testMemoryPressureActsSooner() {
        let recent = c(3), pinned = c(999) { $0.pinned = true }
        XCTAssertEqual(SleepRules.due([recent, pinned], delay: .h4, now: now), [])
        XCTAssertEqual(SleepRules.due([recent, pinned], delay: .h4, pressure: .warning, now: now), [recent.id])
        XCTAssertEqual(Set(SleepRules.due([recent, pinned], delay: .h4, pressure: .critical, now: now)), [recent.id, pinned.id])
        XCTAssertEqual(SleepRules.due([recent], delay: .off, pressure: .warning, now: now), [], "uit = uit, behalve als het echt niet anders kan")
        XCTAssertEqual(SleepRules.due([recent], delay: .off, pressure: .critical, now: now), [recent.id])
    }
    func testExceptionsAreRemembered() {
        let d = UserDefaults(suiteName: "v33-" + UUID().uuidString)!
        SleepRules.setException("discord.com", true, d); SleepRules.setException("a.nl", true, d); SleepRules.setException("a.nl", false, d)
        XCTAssertEqual(SleepRules.exceptions(d), ["discord.com"]); XCTAssertEqual(SleepDelay.stored(d), .m30)
        d.set(0, forKey: SleepDelay.key); XCTAssertEqual(SleepDelay.stored(d), .off)
    }
    func testCPUMeter() {
        var m = CPUMeter()
        XCTAssertNil(m.percent(pid: 1, seconds: 10, now: now))
        XCTAssertEqual(m.percent(pid: 1, seconds: 11, now: now.addingTimeInterval(2))!, 50, accuracy: 0.01)
        XCTAssertNil(m.percent(pid: 1, seconds: 3, now: now.addingTimeInterval(4)), "nieuw proces met hetzelfde nummer")
        m.keep([]); XCTAssertNil(m.percent(pid: 1, seconds: 4, now: now.addingTimeInterval(6)))
        XCTAssertEqual(ByteText.megabytes(163 * 1_048_576), "163 MB"); XCTAssertEqual(ByteText.megabytes(1536 * 1_048_576), "1.5 GB")
    }
    func testClock() { for (s, t) in [(0.0, "0:00"), (187.9, "3:07"), (3729, "1:02:09"), (.nan, "0:00"), (-4, "0:00")] { XCTAssertEqual(MediaClock.text(s), t) } }
    /// Een alarm mag nooit een video laten overspringen.
    func testAlarmNeverTakesAVideoOver() {
        func may(_ bg: Bool, _ unlock: Double? = nil, _ interruption: Double? = nil) -> Bool { TakeoverRules.activationMayTakeOver(wasInBackground: bg, sinceUnlock: unlock, sinceInterruption: interruption) }
        XCTAssertTrue(may(true), "jij opent de app"); XCTAssertTrue(may(true, 30)); XCTAssertTrue(may(true, nil, 600))
        XCTAssertFalse(may(false), "alarmmelding, Siri, bedieningspaneel: app was alleen inactief")
        XCTAssertFalse(may(true, 0.5), "telefoon ontgrendeld om het alarm uit te zetten, JoeToep stond nog open")
        XCTAssertFalse(may(true, nil, 5), "net een alarm of telefoontje gehad")
    }
    func testResumeAfterAlarmIsNotANewChoice() {
        XCTAssertEqual(TakeoverRules.playStamp(previous: 100, fresh: 900, resumedAfterInterruption: true), 100)
        XCTAssertEqual(TakeoverRules.playStamp(previous: 100, fresh: 900, resumedAfterInterruption: false), 900)
        XCTAssertEqual(TakeoverRules.playStamp(previous: 0, fresh: 900, resumedAfterInterruption: true), 900)
        // iPhone speelde sinds 100, alarm; jij begon om 500 op de Mac. De iPhone gaat om 900 vanzelf verder: de Mac mag niet stoppen.
        // De oude stempel (100) verliest van het apparaat waar je intussen keek (500).
        XCTAssertLessThan(TakeoverRules.playStamp(previous: 100, fresh: 900, resumedAfterInterruption: true), 500)
    }
}
