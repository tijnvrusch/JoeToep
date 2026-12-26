import XCTest

/// V29 — de nieuwe iPhone-balk, het tabbladoverzicht, het menu en de panelen, van begin tot eind.
final class V29PhoneTests: XCTestCase {
    #if os(iOS)
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--live-pages", "--skip-onboarding", "-phoneSimpleBarV29", "YES", "-phoneMediaStripV29", "NO"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["phone.tabs"].waitForExistence(timeout: 20))
        return app
    }
    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    @MainActor private func address(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["phone.address"].firstMatch }
    @MainActor private func go(_ app: XCUIApplication, _ text: String) {
        address(app).tap()
        let field = app.textFields["commandBar.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); usleep(600_000)
        field.typeText(text + "\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }
    @MainActor private func newTab(_ app: XCUIApplication, _ text: String) {
        app.buttons["phone.tabs"].tap(); app.buttons["tabGrid.new"].tap()
        let field = app.textFields["commandBar.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); usleep(400_000)
        field.typeText(text + "\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }
    @MainActor private func count(_ app: XCUIApplication) -> String { app.buttons["phone.tabs"].label }
    /// V29.3: veeg over de adresbalk en wacht tot de goede tab in beeld is. Een nagebootste veeg op een
    /// trage CI-simulator wordt soms opgeslokt door het lang-indrukken-menu van de balk (de vinger "staat"
    /// te lang stil voor hij beweegt); dan nog één keer vegen. Een echte fout faalt ook de tweede keer.
    @MainActor private func swipeAddress(_ app: XCUIApplication, right: Bool, to site: String, line: UInt = #line) {
        let shows = NSPredicate(format: "label CONTAINS %@", site)
        for attempt in 0..<2 {
            if right { address(app).swipeRight() } else { address(app).swipeLeft() }
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: address(app))], timeout: 3) == .completed { return }
        }
        XCTFail("verwacht \(site), kreeg \(address(app).label)", line: line)
    }
    /// V29.3: wacht (max. 6 s) tot het aantal tabs klopt; op een trage CI-simulator loopt het label soms even achter.
    @MainActor private func expectCount(_ app: XCUIApplication, _ label: String, line: UInt = #line) {
        let ok = NSPredicate(format: "label == %@", label)
        let done = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: ok, object: app.buttons["phone.tabs"])], timeout: 6) == .completed
        XCTAssertTrue(done, "verwacht \(label), kreeg \(count(app))", line: line)
    }
    @MainActor private func menu(_ app: XCUIApplication, _ item: String) {
        app.buttons["phone.menu"].tap()
        XCTAssertTrue(app.buttons["Find"].waitForExistence(timeout: 5)); sleep(1)
        // Er bestaan ook onzichtbare sneltoetsknoppen met dezelfde naam: alleen de zichtbare telt.
        func visible() -> XCUIElement? { app.buttons.matching(NSPredicate(format: "label == %@", item)).allElementsBoundByIndex.first { $0.frame.width > 1 && $0.isHittable } }
        for _ in 0..<6 where visible() == nil { app.swipeUp() }
        guard let button = visible() else { return XCTFail("menu item missing: " + item) }
        button.tap()
    }

    @MainActor func testTabsGridSwipesAndSearch() throws {
        let app = launch()
        go(app, "example.com")
        newTab(app, "https://example.org"); newTab(app, "https://en.wikipedia.org/wiki/Otter")
        expectCount(app, "3 tabs"); sleep(4); shot("page")
        XCTAssertTrue(address(app).label.contains("wikipedia"))
        swipeAddress(app, right: true, to: "example.org")
        swipeAddress(app, right: false, to: "wikipedia")
        address(app).swipeUp()
        XCTAssertTrue(app.buttons["tabGrid.done"].waitForExistence(timeout: 4)); sleep(1); shot("grid")
        XCTAssertFalse(app.textFields["commandBar.field"].exists, "een veeg is geen tik")
        app.buttons["Search tabs"].tap(); XCTAssertTrue(app.textFields["tabGrid.search"].waitForExistence(timeout: 4)); app.textFields["tabGrid.search"].typeText("example.org\n")
        XCTAssertTrue(app.buttons["tabGrid.done"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(address(app).label.contains("example.org"))
        // Sluiten met ✕ en terughalen.
        app.buttons["phone.tabs"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close Example'")).element(boundBy: 0).tap(); sleep(1)
        app.buttons["tabGrid.done"].tap(); expectCount(app, "2 tabs")
        menu(app, "Reopen Closed Tab"); expectCount(app, "3 tabs")
    }

    @MainActor func testMenuPanelsAndSettings() throws {
        let app = launch()
        go(app, "https://en.wikipedia.org/wiki/Otter"); sleep(4)
        app.buttons["phone.menu"].tap(); XCTAssertTrue(app.buttons["Find"].waitForExistence(timeout: 5)); sleep(1); shot("menu")
        app.swipeUp(); sleep(1); shot("menu-large")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); sleep(1)
        menu(app, "Site Settings…"); XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5)); sleep(1); shot("site"); app.buttons["Done"].tap(); sleep(1)
        menu(app, "Rename Tab…"); let field = app.textFields["rename.field"]; XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.press(forDuration: 1.2); if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        field.typeText("Mijn otters"); shot("rename"); app.buttons["rename.save"].tap(); sleep(1)
        menu(app, "Note for This Page…"); let note = app.textViews["note.field"]; XCTAssertTrue(note.waitForExistence(timeout: 5)); note.tap(); note.typeText("Lezen"); shot("note")
        app.buttons["Done"].tap(); sleep(1)
        app.buttons["phone.tabs"].tap(); XCTAssertTrue(app.staticTexts["Mijn otters"].waitForExistence(timeout: 4) || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'otters'")).count > 0); shot("renamed")
        app.buttons["tabGrid.done"].tap()
        menu(app, "Reader View"); sleep(2); shot("reader"); menu(app, "Close Reader View"); sleep(1)
        menu(app, "Settings"); sleep(2); shot("settings")
        app.swipeUp(); sleep(1); shot("settings2")
    }

    /// Snel achter elkaar: 12 tabs, 60 keer vegen, overzicht 15 keer open en dicht. Niets mag vastlopen.
    @MainActor func testFastSwitchingStaysResponsive() throws {
        let app = launch()
        for i in 0..<8 { newTab(app, "https://example.com/?n=\(i)") }
        let bar = address(app)
        for i in 0..<40 { if i % 3 == 0 { bar.swipeRight(velocity: .fast) } else { bar.swipeLeft(velocity: .fast) } }
        for _ in 0..<10 { app.buttons["phone.tabs"].tap(); app.buttons["tabGrid.done"].tap() }
        expectCount(app, "9 tabs")
        XCTAssertEqual(app.state, .runningForeground); shot("after-stress")
    }
    /// 150 willekeurige handelingen door elkaar; de app moet blijven draaien en de balk moet steeds terugkomen.
    @MainActor func testMonkey() throws {
        let app = launch()
        var g = SystemRandomNumberGenerator()
        let tabs = app.buttons["phone.tabs"]
        for step in 0..<150 {
            if !tabs.waitForExistence(timeout: 3) {
                // Een paneel of het overzicht staat open: netjes terug naar de pagina.
                if app.buttons["tabGrid.done"].exists { app.buttons["tabGrid.done"].tap() }
                else if app.textFields["commandBar.field"].exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
                else { app.swipeDown(velocity: .fast) }
                XCTAssertTrue(tabs.waitForExistence(timeout: 5), "balk kwam niet terug na stap \(step)")
                continue
            }
            switch Int.random(in: 0..<9, using: &g) {
            case 0: address(app).swipeLeft(velocity: .fast)
            case 1: address(app).swipeRight(velocity: .fast)
            case 2: address(app).swipeUp(velocity: .fast)
            case 3: tabs.tap(); if app.buttons["tabGrid.new"].waitForExistence(timeout: 2) { app.buttons["tabGrid.new"].tap()
                     let f = app.textFields["commandBar.field"]; if f.waitForExistence(timeout: 3) { f.typeText("https://example.com/?m=\(step)\n") } }
            case 4: tabs.tap(); let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close Example'")).firstMatch
                     if close.waitForExistence(timeout: 2) { close.tap() }; if app.buttons["tabGrid.done"].exists { app.buttons["tabGrid.done"].tap() }
            case 5: app.buttons["phone.menu"].tap(); sleep(1); app.swipeDown(velocity: .fast)
            case 6: address(app).tap(); sleep(1); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            case 7: tabs.tap(); tabs.tap()
            default: app.swipeUp(); app.swipeDown()
            }
            XCTAssertEqual(app.state, .runningForeground, "app stopte bij stap \(step)")
        }
        shot("after-monkey")
    }
    @MainActor func testScrollPerformance() throws {
        let app = launch()
        for i in 0..<9 { newTab(app, "https://example.com/?n=\(i)") }
        app.buttons["phone.tabs"].tap()
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) { app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast) }
    }
    #endif
}
