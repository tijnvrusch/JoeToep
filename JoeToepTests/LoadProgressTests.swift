import XCTest
@testable import JoeToep

/// V34.1 — de laadstreep op de iPhone: eigenschappen die bij elke volgorde van meldingen moeten kloppen, ook bij onzin.
final class LoadProgressTests: XCTestCase {
    private typealias Dice = V34FuzzTests.Dice
    private let frame = 1.0 / 120
    /// Een lading met willekeurige meldingen: sprongen, dalingen (doorverwijzing), een oude 1,0 en onzin.
    private func random(_ d: inout Dice, from t0: Double, seconds: Double, step: (inout LoadProgress, Double) -> Void) -> LoadProgress {
        var p = LoadProgress(at: t0, estimate: 0.1), t = t0
        while t < t0 + seconds {
            t += frame
            if d.chance(4) { p.report([Double(d.below(1000)) / 1000, 0.1, 1, 0, -3, .nan, .infinity, 0.5][d.below(8)], at: t) }
            step(&p, t)
        }
        return p
    }

    // MARK: Begin

    func testStartsVisibleRightAway() {
        let p = LoadProgress(at: 50)
        XCTAssertEqual(p.value(at: 50), 0.08, accuracy: 1e-9)
        XCTAssertEqual(p.value(at: 50.07), 0.10, accuracy: 0.004)
        XCTAssertEqual(p.opacity(at: 50), 0); XCTAssertEqual(p.opacity(at: 50.06), 1, accuracy: 1e-9)
        XCTAssertEqual(p.value(at: 49), 0.08, accuracy: 1e-9, "een beeld van net voor het begin geeft geen rare plek")
    }
    /// Zonder enig nieuws kruipt hij ongeveer zo snel als Safari (0,10 → 0,29 in 5 s) en steeds langzamer, maar altijd zichtbaar.
    func testCreepsLikeSafariWithoutNews() {
        let p = LoadProgress(at: 0)
        XCTAssertEqual(p.value(at: 5), 0.29, accuracy: 0.03)
        XCTAssertEqual(p.speed(at: 1), 0.05, accuracy: 0.01)
        var last = Double.infinity
        for t in stride(from: 0.5, through: 60, by: 0.5) { let v = p.speed(at: t); XCTAssertLessThan(v, last); XCTAssertGreaterThan(v, 0.002); last = v }
        XCTAssertLessThan(p.value(at: 100_000), LoadProgress.top)
    }

    // MARK: Tijdens het laden

    func testNeverStillNeverBackNeverAJump() {
        for seed in 0..<400 {
            var d = Dice(state: UInt64(seed)), last = LoadProgress(at: 0).value(at: 0)
            _ = random(&d, from: 0, seconds: 12) { p, t in
                let v = p.value(at: t), step = v - last; last = v
                XCTAssertGreaterThan(step, 0.00001, "begingetal \(seed), \(t) s: staat stil of gaat terug")
                XCTAssertLessThan(step, 0.012, "begingetal \(seed), \(t) s: sprong")
                XCTAssertLessThan(v, LoadProgress.top)
                XCTAssertGreaterThan(p.speed(at: t), 0)
            }
        }
    }
    /// Bij elke melding dezelfde plek en dezelfde vaart als net ervoor: geen knik.
    func testNewsBendsTheMovementWithoutAKink() {
        for seed in 0..<400 {
            var d = Dice(state: UInt64(seed) &+ 9000), p = LoadProgress(at: 0), t = 0.0
            for _ in 0..<60 {
                t += Double(d.below(400)) / 1000
                let before = p; p.report(Double(d.below(1100)) / 1000, at: t)
                XCTAssertEqual(p.value(at: t), before.value(at: t), accuracy: 1e-9, "begingetal \(seed)")
                XCTAssertEqual(p.speed(at: t), before.speed(at: t), accuracy: 1e-9, "begingetal \(seed)")
            }
        }
    }
    func testSpeedIsTheSlopeOfThePlace() {
        for seed in 0..<60 {
            var d = Dice(state: UInt64(seed) &+ 500)
            var p = random(&d, from: 0, seconds: 1 + Double(d.below(3))) { _, _ in }
            let from = p.since(), h = 1e-6
            if d.chance(70) { p.report(1, at: from); p.end(at: from, rocket: d.chance(70)) }
            for i in 1..<200 {
                let t = from + (p.flies ? LoadProgress.pause : 0) + Double(i) * 0.0021
                if p.flies, p.value(at: t + h) >= 1 { break }
                XCTAssertEqual((p.value(at: t + h) - p.value(at: t - h)) / (2 * h), p.speed(at: t), accuracy: 0.002, "begingetal \(seed)")
            }
        }
    }
    /// 0,5 van WebKit (de eerste opmaak) wordt een glijbeweging van ruim een halve seconde die niet doorschiet.
    func testAStepBecomesAGlide() {
        var p = LoadProgress(at: 0); let from = p.value(at: 0.5)
        XCTAssertTrue(p.report(0.5, at: 0.5))
        let goal = 0.5 * LoadProgress.reach
        var t = 0.5; while p.value(at: t) < from + 0.632 * (goal - from) { t += 0.001 }
        XCTAssertGreaterThan(t - 0.5, 0.45); XCTAssertLessThan(t - 0.5, 0.8)
        XCTAssertEqual(p.value(at: 2), goal, accuracy: 0.05)
        XCTAssertLessThan(p.speed(at: 3.5), 0.03, "daarna weer gewoon kruipen")
    }
    /// Een doorverwijzing of tweede lading laat WebKit's schatting zakken.
    func testLowerNewsChangesNothing() {
        var p = LoadProgress(at: 0); p.report(0.7, at: 0.3); let before = p
        for e in [0.1, 0, 0.5, 0.7, -1, .nan] { XCTAssertFalse(p.report(e, at: 1)) }
        XCTAssertEqual(p.value(at: 4), before.value(at: 4)); XCTAssertEqual(p.speed(at: 4), before.speed(at: 4))
        XCTAssertTrue(p.report(0.9, at: 2), "daarna gewoon weer verder")
    }

    // MARK: Einde

    func testRocketReachesTheEndWhileFading() {
        for seed in 0..<400 {
            var d = Dice(state: UInt64(seed) &+ 40_000)
            var p = random(&d, from: 0, seconds: 0.12 + Double(d.below(6000)) / 1000) { _, _ in }
            let asked = p.since() + Double(d.below(300)) / 1000 + 0.12, t0 = asked + LoadProgress.pause, before = p
            p.report(1, at: asked); p.end(at: asked)
            XCTAssertTrue(p.flies)
            XCTAssertEqual(p.value(at: asked + 0.02), before.value(at: asked + 0.02), "tot de raket gaat alles gewoon door")
            XCTAssertEqual(p.value(at: t0), before.value(at: t0), accuracy: 1e-9); XCTAssertEqual(p.speed(at: t0 + 1e-7), before.speed(at: t0), accuracy: 0.001, "zachte aanzet")
            XCTAssertLessThan(p.value(at: t0 + 0.11), 1); XCTAssertEqual(p.value(at: t0 + 0.25), 1)
            var last = p.value(at: t0), light = p.opacity(at: t0)
            XCTAssertEqual(light, 1)
            for i in 1...60 {
                let t = t0 + Double(i) * frame, v = p.value(at: t), o = p.opacity(at: t)
                XCTAssertGreaterThanOrEqual(v, last, "begingetal \(seed)"); XCTAssertLessThanOrEqual(v, 1); XCTAssertLessThanOrEqual(o, light)
                if last < 1 { XCTAssertGreaterThan(v, last) }
                last = v; light = o
            }
            XCTAssertEqual(light, 0, accuracy: 1e-9); XCTAssertEqual(p.over ?? 0, t0 + LoadProgress.fade, accuracy: 1e-9)
            XCTAssertGreaterThan(p.opacity(at: t0 + 0.18), 0.5, "goed te zien dat hij het eind haalt")
        }
    }
    /// ✕, mislukt of rustige animaties: uitdoven waar hij is.
    func testStoppingFadesInPlace() {
        for complete in [false, true] {
            var p = LoadProgress(at: 0, estimate: 0.1); p.report(0.8, at: 0.4); if complete { p.report(1, at: 0.6) }
            let at = p.value(at: 0.7), speed = p.speed(at: 0.7)
            p.end(at: 0.7, rocket: !complete)   // zonder verse 1,0 is er sowieso geen raket
            XCTAssertFalse(p.flies); XCTAssertTrue(p.isEnding)
            XCTAssertEqual(p.value(at: 0.7), at, accuracy: 1e-9); XCTAssertEqual(p.speed(at: 0.7 + 1e-9), speed, accuracy: 1e-6)
            XCTAssertGreaterThan(p.value(at: 5), at); XCTAssertLessThan(p.value(at: 5), at + 0.08)
            XCTAssertEqual(p.opacity(at: 0.7), 1); XCTAssertEqual(p.opacity(at: 0.9), 0.5, accuracy: 0.01); XCTAssertEqual(p.opacity(at: 1.1), 0, accuracy: 1e-9)
        }
    }
    /// WebKit's schatting staat bij het begin vaak nog op de 1,0 van de vorige pagina. Dat is geen einde, en zonder verse 1,0 geen raket.
    func testAnOldOneIsNotTheEnd() {
        var p = LoadProgress(at: 0, estimate: 1); let calm = p
        XCTAssertFalse(p.report(1, at: 0.02))
        for t in stride(from: 0.05, to: 3, by: 0.05) { XCTAssertEqual(p.value(at: t), calm.value(at: t)); XCTAssertEqual(p.opacity(at: t), calm.opacity(at: t)) }
        XCTAssertFalse(p.isEnding)
        var q = p; q.end(at: 2); XCTAssertFalse(q.flies, "alleen een oude 1,0 gezien")
        p.report(0.1, at: 0.1); q = p; q.end(at: 2); XCTAssertFalse(q.flies, "de echte lading begon daarna en werd nooit 1,0")
        p.report(1, at: 2); XCTAssertFalse(p.isEnding, "ook een verse 1,0 is niet het einde"); p.end(at: 2.01); XCTAssertTrue(p.flies)
    }
    /// Een geblokkeerd adres of een anker: hooguit een zweem, nooit een raket.
    func testABlinkIsHardlySeen() {
        for ms in stride(from: 0, through: 99, by: 3) {
            let t = Double(ms) / 1000
            var p = LoadProgress(at: 0, estimate: 1); p.report(0.1, at: t / 2); p.report(1, at: t); p.end(at: t)
            XCTAssertFalse(p.flies)
            XCTAssertLessThan(p.value(at: 10), 0.14)
            XCTAssertLessThanOrEqual(p.opacity(at: t), min(1, t / 0.05), "\(ms) ms")
            XCTAssertEqual(p.opacity(at: t + LoadProgress.fade), 0, accuracy: 1e-9)
        }
    }
    /// Ook als de vorige pagina eerst nog even antwoord moest geven voordat WebKit begon: dan telt pas vanaf WebKit's begin.
    func testABlinkAfterWaitingIsStillABlink() {
        var p = LoadProgress(at: 0, estimate: 1); p.report(0.1, at: 0.4); p.report(1, at: 0.43); p.end(at: 0.43)
        XCTAssertFalse(p.flies)
    }
    func testNothingHappensAfterTheEnd() {
        var p = LoadProgress(at: 0, estimate: 0.1); p.report(0.5, at: 0.3); p.report(1, at: 1); p.end(at: 1); let before = p
        XCTAssertFalse(p.report(0.9, at: 1.1)); p.end(at: 1.2, rocket: false)
        XCTAssertEqual(p, before)
    }

    // MARK: Opnieuw beginnen en van tab wisselen

    /// Een nieuwe pagina terwijl de vorige nog liep: de oude streep dooft uit op zijn plek, de nieuwe begint vooraan.
    func testStartingAgainNeverRunsBack() {
        var old = LoadProgress(at: 0); old.report(0.9, at: 0.2); old.end(at: 1.5)
        let new = LoadProgress(at: 1.5)
        var a = old.value(at: 1.5), b = new.value(at: 1.5)
        XCTAssertEqual(b, 0.08, accuracy: 1e-9)
        for i in 1...60 {
            let t = 1.5 + Double(i) * frame
            XCTAssertGreaterThanOrEqual(old.value(at: t), a); XCTAssertGreaterThan(new.value(at: t), b)
            a = old.value(at: t); b = new.value(at: t)
        }
        XCTAssertEqual(old.opacity(at: 2), 0, accuracy: 1e-9); XCTAssertEqual(new.opacity(at: 2), 1)
    }
    /// Een pagina die je meteen doorstuurt: WebKit is klaar en begint een paar milliseconden later opnieuw. Eén doorlopende streep.
    func testSentOnRightAwayIsOneMovement() {
        for rocket in [true, false] {
            var p = LoadProgress(at: 0, estimate: 0.1); p.report(0.5, at: 0.2); let calm = p
            p.report(1, at: 0.9); p.end(at: 0.9, rocket: rocket)
            var late = p; XCTAssertFalse(late.goOn(at: 0.95), "te laat: het einde is al te zien"); XCTAssertEqual(late, p)
            XCTAssertTrue(p.goOn(at: 0.92)); XCTAssertFalse(p.isEnding)
            for t in stride(from: 0.92, to: 4, by: 0.1) { XCTAssertEqual(p.value(at: t), calm.value(at: t)); XCTAssertEqual(p.opacity(at: t), 1) }
            p.end(at: 2); XCTAssertFalse(p.flies, "de 1,0 van de eerste pagina telt niet voor de tweede")
        }
        var fresh = LoadProgress(at: 0); XCTAssertFalse(fresh.goOn(at: 0.1), "nog bezig")
    }
    func testJoiningATabThatIsAlreadyLoading() {
        for e in [0.2, 0.5, 0.77, 0.95] {
            let p = LoadProgress(joining: e, at: 100)
            XCTAssertEqual(p.value(at: 100), e * LoadProgress.reach, accuracy: 0.01); XCTAssertEqual(p.opacity(at: 100), 1)
            XCTAssertGreaterThan(p.speed(at: 100), 0); XCTAssertLessThan(p.speed(at: 100), 0.07, "hij kruipt meteen door, zonder aanloop")
        }
        for e in [0, 0.1, 1, .nan] { XCTAssertEqual(LoadProgress(joining: e, at: 100), LoadProgress(at: 100, estimate: e), "niets bekend, of een oude 1,0") }
        var p = LoadProgress(joining: 0.5, at: 100); p.report(1, at: 100.02); p.end(at: 100.02); XCTAssertTrue(p.flies, "hij was al lang bezig")
    }

    // MARK: Wat er op het scherm komt

    /// Core Animation trekt rechte lijnen tussen de momenten die wij uitrekenen: dat scheelt nooit een kwart beeldpunt.
    func testTheFilmFollowsTheFormula() {
        for seed in 0..<40 {
            var d = Dice(state: UInt64(seed) &+ 70_000)
            let p = random(&d, from: 0, seconds: 0.05 + Double(d.below(2000)) / 1000) { _, _ in }, now = p.since()
            let films = [LoadProgress.ticks(from: now, to: max(now, p.settled)), LoadProgress.creepTicks(from: max(now, p.settled))]
            XCTAssertEqual(films[0].last, films[1].first)
            XCTAssertGreaterThan(films[1].last ?? 0, now + 600)
            XCTAssertLessThan(films[0].count + films[1].count, 400)
            for film in films {
                for (a, b) in zip(film, film.dropFirst()) {
                    XCTAssertLessThan(a, b)
                    XCTAssertEqual((p.value(at: a) + p.value(at: b)) / 2, p.value(at: (a + b) / 2), accuracy: 0.25 / 800, "begingetal \(seed)")
                }
            }
        }
    }
}

private extension LoadProgress {
    /// Het laatste moment waarop de beweging veranderde (of het begin).
    func since() -> Double { max(start, settled > start + 0.3 ? settled - 2.4 : start) }
}
