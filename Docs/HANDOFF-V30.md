# Overdracht na V29.0 (29.0.0, build 44)

## Waar staat wat
- **iPhone**: `Views/PhoneBar.swift` (balk, menu, `PhoneLayout`), `Views/TabGrid.swift` (overzicht iPhone/iPad). `PlayerControlBar` heeft een deel `.media`. De oude indeling werkt nog (sleutel `phoneSimpleBarV29`).
- **Pure logica**: `Models/V29Logic.swift` (sites, opruimen, zoekwoorden, notities, vegen, bestandsnamen), getest in `V29LogicTests` (ook op Linux).
- **Vensters en tabmenu**: `Views/V29Panels.swift` (`WorkspacePanel`, gedeeld `TabMenu`), instellingen in `Views/V29Settings.swift`.
- **Browserbasis**: `Support/FileDownloads.swift` (WKDownload), `Browser/WebSession+Dialogs.swift` (bevestigen, invullen, HTTP-inlog), uploadvenster in `WebSession` (WKUIDelegate).
- **Voorvertoning**: `isFeedPreview` in `playerBridge.js`.

## Testen
- iPhone-bediening: schema `JoeToepUITests`, klasse `V29PhoneTests`; draait in CI (taak "iPhone-bediening", schermafbeeldingen in artifact `iphone-ui`). Start met `--uitesting --live-pages`: echte pagina's, losse opslag, geen tab-sync.
- Op deze Mac werkt de testrunner niet in de iOS 27-bètasimulator. Ook wacht WebKit daar eindeloos op de Schermtijd-dienst; `Support/SimulatorWorkaround.swift` omzeilt dat (alleen in simulatorbuilds).
- De Mac-tests starten de app en sluiten daarbij een draaiende JoeToep. Start hem daarna opnieuw.
- De Mac-tests delen de instellingen met de echte app. `JoeToepTests/TestDefaultsGuard.swift` bewaart ze vooraf en zet ze terug; laat `parallelizable = NO` in het schema staan. Twee testprocessen tegelijk hadden op 11-12-2026 test-Spaces in de echte app achtergelaten (hersteld).

## V29.1
- Adrespil → zoekveld: `AddressMorph` (matchedGeometryEffect, gedeelde `Namespace` in `PlayerShellView`); op de iPhone staat het veld onderaan (`solid` in `CommandBarOverlay`).
- Tabwissel-animatie: `slide(_:)` en `Motion.spring` in `WorkspaceTabStack` (niet tijdens Split View).
- Tests: `testV29WorkspaceStress` (3 × 1000 willekeurige acties), `testClosedTabsAreReleased` (geheugenlekken), servertests (Mac), `V29PhoneTests.testMonkey` (CI). Elke test heeft in CI een tijdslimiet van 240 s.
- Een gratis Apple-account laat maar 3 eigen apps tegelijk toe: UI-tests op de eiFoon zelf kunnen niet (de testrunner zou de 4e zijn).
- Open punt: een lege Space "New Space" in de Mac-app van Tijn, waarschijnlijk per ongeluk gemaakt via de (toen nog aanklikbare) onzichtbare +-knop. Niet verwijderd zonder zijn akkoord.
