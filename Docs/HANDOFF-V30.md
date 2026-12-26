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
- (Opgehelderd) De Space "New Space" met het muziekicoon heeft Tijn zelf gemaakt.

## V29.2
- Vegen tussen Spaces op alle apparaten (`SpaceSwipe` in `Models/V29Logic.swift`, `Support/SidebarSwipe.swift` op de Mac, `TabGrid`/`PhoneBar` op iOS), Space-naam als toast (`SpaceToast`).

## V29.3
- `Views/SpacePager.swift`: `SpacePagerModel` (@Observable) + `SpacePager`. De actieve Space en (tijdens het vegen) de buur-Space staan naast elkaar. Alleen de pager leest `offset`/`side`, zodat de zijbalk en het overzicht niet per frame opnieuw worden opgebouwd. Na het loslaten gebeurt het wisselen in dezelfde animatie als `offset → 0` en `side = -step`. Elke pagina loopt zo van zijn huidige plek naar zijn eindplek, en `side = 0` volgt in de completion.
- Pagina's zijn eigen views zonder closures (`SidebarSpacePage`, `TabGridPage`) en nemen hun Space als parameter. Daarvoor heeft `BrowserWorkspace` nu `tabs(in:space:)`, `pinnedTabs(space:)`, `groups(space:)`, `tabs(space:)` en `isIn(_:space:)`.
- `SpaceSwipe.pageWidth` geeft 1-op-1 meeschuiven, met weerstand pas voorbij een hele pagina. `finish` werkt met projectie plus een flick-regel. `springVelocity` levert de beginvaart voor `Motion.swipe(velocity:)` (interpolatingSpring).
- 120 Hz: `CADisableMinimumFrameDurationOnPhone` in `JoeToep/Info.plist`.
- `PressStyle` (Design/Motion.swift) voor knoppen. De selectie in de zijbalk gebruikt `matchedGeometryEffect` met één naamruimte per pagina.
- De downloadtest draait alleen nog op de Mac: WebKit bleef in de iOS-simulator van CI soms hangen.

## V31.0 (18 december 2026)
- **Pauzes op iPhone**: oorzaak was YouTube's app-reclame (`response.overlay.upsellDialogRenderer` / `bottomSheetOverlayRenderer`), die zelf `pauseVideo()` aanroept. `adShield.js` haalt die uit de data (`stripPromo`, alleen mobiel, los van de adblocker) en heeft een vangnet op het `pause`-event.
- **AirPods (V31.1)**: nooit zelf de audiosessie activeren (WebKit's GPU-proces onderbreekt die → app krijgt `interruption began` → pauze). In plaats daarvan `HeadphoneMemory` + `JTSetPageAudioMuted`: pagina dempen tot de route van Speaker naar Bluetooth gaat, max. 2,2 s. WebKit blijft dan gewoon zijn sessie en smart routing starten.
- **Meten op de iPhone**: `Library/Caches/audio-log.txt` in de app-container: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier nl.tijn.JoeToep --source Library/Caches/audio-log.txt --destination …`.
- **Fullscreen**: WebKit's fullscreen-venster heeft op iOS 27 `windowLevel` 9. Automatisch fullscreen wacht 0,45 s; `repairFullscreen` herstelt een fullscreen zonder venster.
- **Browse for Me**: `Models/BrowseForMe.swift` (puur), `Support/BrowseForMeModel.swift`, `Views/BrowseForMeView.swift`; ingang in de zoekbalk.
- Op Tijns iPhone stond `animationStyleV15 = off`; V31 zet dat één keer op `smooth`.

## V31.2 (18 december 2026)
- **✕ in Apples speler (iOS 27)**: volgorde is modus → `inline`, dan `pause`, dan pas `webkitpresentationmodechanged`/`webkitendfullscreen` (±5 ms). `nativeFullscreenOpen` (mediaCompatibility.js) en `nativeOpen` (playbackControls.js) houden daarom bij of de speler nog open is; een pauze daartussen is nooit die van de gebruiker.
- **Afgelopen video**: `ResumeRule` (Models/AudioPolicy.swift) bewaart 0 in plaats van de eindpositie; `WebSession.resumeURL` haalt een oude `t=` uit het adres.
- **Mediapaneel ▶**: `MediaHub.run("play")` roept eerst `releaseQuiet()` aan, anders ziet de stil-bewaking het als autoplay.
- **DockDoor Pro** op Tijns Mac sluit apps na hun laatste venster ("quitAppWhenLastWindowClosed"), ook JoeToep. De testapp negeert die opdracht (`TestDefaultsGuard`). Vervang `NSPrincipalClass` nooit voor een proef: dan staat de bewaking van Tijns instellingen uit.
- **Lokaal testen op iPhone**: `xcodebuild test` krijgt met deze beta-Xcode geen verbinding met de simulators. Bedien de app met de simulatortool, of push naar een `test/…`-branch met `.github/workflows/uitgebreid.yml` (iPhone, iPad, PiP/rotatie, willekeurig tikken; uitslag staat in het artifact, de run wordt niet rood).
- **CI**: `retry.yml` start alleen de nieuwste commit opnieuw. De belastingstest is in de iOS-simulator lichter (300 stappen); de Mac draait 3 × 1000.
- **Nog niet bevestigd**: overgang speaker → AirPods op de echte iPhone (audio-log.txt), en fullscreen met de hand op de Mac.

## V32.0 (18 december 2026)
- **Zoekbalk**: pure logica in `Models/CommandRanking.swift` (`CommandRanking`, `QuickMath`, `SearchSuggestParser`), index en suggesties in `Support/CommandIndex.swift`. De index wordt bij het openen één keer opgebouwd. Suggesties staan achteraan, zodat een gekozen regel niet verspringt.
- **Enter blijft zoeken** (wens van Tijn sinds V26): de adresaanvulling werkt alleen met Tab of →.
- **iOS-tekstveld**: `Components/CommandTextField.swift` (UITextField). Niet terug naar SwiftUI's `TextField`: die verloor op iOS 27 de laatste letter van een hardwaretoetsenbord.

## V33.0 (24 december 2026)
- **Slapende tabs**: regels in `Models/TabSleep.swift` (puur), lus in `Support/TabSleeper.swift`, `WebSession.sleep/wake`. Het webproces wordt echt beëindigd (`_killWebContentProcessAndResetState`); `interactionState` bewaart geschiedenis en scrollpositie. Videotabs gaan terug via `resumeURL`.
- **Taakbeheer**: `Support/TaskMonitor.swift` + `Views/TaskManagerView.swift`; cijfers via `JTWebProcesses()` / `JTHelperProcesses()`.
- **Overnemen**: `Support/ActivationTracker.swift` en `Models/TakeoverRules.swift`. De hand-over gaat bij `didEnterBackground`, niet meer bij `willResignActive`.
- **AirPods-wissel na een alarm**: de Mac-log (`log show --predicate 'process == "audioaccessoryd"'`) toonde op 23 en 24 december elke ±21 s een geluidspuls van de iPhone, afkomstig van de app Dick Tate (herstart zijn microfoon na een onderbreking). Dat wordt in dát project opgelost. In JoeToep is bewust geen "AirPods terugpakken" gebouwd: niet te testen zonder iPhone, met kans op heen-en-weer springen.
- **Dempen**: `applyPageMute()` combineert "tab gedempt" en "wachten op AirPods" (`holdsPageAudio`). Nooit `video.muted` zetten: YouTube bewaart dat voor alle tabs.
- **Speler in de zijbalk**: `PlayingTabs` volgt `isPlaying` van alle tabs buiten de view om. Een `onReceive`/`onDisappear` op een `Group` met wisselende inhoud gaf een eindeloze lus (app hing); `V33NowPlayingTests` bewaakt dat.
- **Testbewaker**: een afgebroken testrun liet `test-defaults-backup.plist` achter; de vólgende testrun zette die terug over nieuwere tabs heen. De echte app (Debug, Mac) herstelt en verwijdert die kopie nu zelf bij de start (`JoeToepApp.finishAbortedTestRun`).
- **Gemeten**: een geoptimaliseerde bouw start niet sneller (±600 ms tot het venster, vooral AppKit/WebKit). Scripts tijdens het afspelen, in een nagebouwde speler: 5,0 % processor met alle scripts, 4,4–4,7 % zonder. Op echte YouTube gaf één eerdere losse meting 16,6 % tegen 6,7 % kaal (kwaliteit en pagina niet gelijk); dat is niet herhaald.
- **Nog niet bevestigd**: alles op de echte iPhone (was niet beschikbaar), het alarm met AirPods.

## V34.0 (24 december 2026)
- **Autocorrectie**: `CommandTextField.updateUIView` kreeg verouderde SwiftUI-renders binnen en schreef die terug. `Models/TextEcho.swift` onthoudt 1,5 s lang wat er in het veld stond en negeert die waarden; vergeten zodra de nieuwste terugkwam bleek fout (spatie weg, spatie terug). `V34FuzzTests` bewaakt dat. Een echte wijziging naar een tekst van zonet komt via `checkLater` (0,12 s). Ook getest met een eigen testtoetsenbord dat verwijderen en invoegen vlak na elkaar doet (11 rondes, 0 letters kwijt).
- **Minispeler**: `Views/MediaCard.swift` (`MediaCard` gedeeld door zijbalk en iPhone, `PhoneNowPlaying`), keuze in `MiniPlayerRule`. `PlayingTabs.inPiP` verbergt hem tijdens PiP. Mislukt PiP bij een tabwissel, dan pauzeert `WebSession` de tab alleen nog als `PhoneNowPlaying.isAvailable` onwaar is.
- **Lege webprocessen (iOS)**: iOS start voor elke `WKWebView` een proces, ook zonder pagina. `delaysWebProcessLaunchUntilFirstLoad` werkt daar niet. `WebSession.dropUnusedProcess()` beëindigt ze; `QuietWebView.evaluateJavaScript` voorkomt dat een script ze weer start.
- **Voorbeelden op schijf**: `TabPreviewDisk` in Caches/TabPreviews, nooit privétabs.
- **Snelle acties**: `Info.plist` + `Support/QuickActions.swift`. Zowel met de app open als koud gestart geprobeerd.
- **`PasteButton`** van SwiftUI reageerde niet op tikken van de simulatortool; daarom een gewone knop (iOS vraagt dan soms toestemming).
- **Te groot beeld na liggend volledig scherm**: één keer gezien in de simulator, daarna niet meer. `checkFit` in `playbackControls.js` is alleen met een JS-test bewezen.
- **Extra controles**: hele Mac-testreeks onder ThreadSanitizer en AddressSanitizer (0 meldingen). `Scripts/linux_swift_tests.sh` werkt nu ook met de Swift van de Mac (±20 s).

## V34.1 (25 december 2026)
- **Laadbalk (iPhone)**: `Models/LoadProgress.swift` is de formule, `Views/FluidProgressBar.swift` geeft hem vooruit aan Core Animation. Begin en einde volgen `WebSession.isLoading`, niet `estimatedProgress`.
- **Laadstatus**: `isLoading` wordt meteen true bij `load()`/`reload()`; WebKit's eigen `isLoading` is het vangnet. ✕ = `WebSession.stopLoading()`, niet `webView.stopLoading()`.
- **Tab zonder pagina**: `Models/PageProblem.swift` + `Views/PageProblemView.swift`. "Open Anyway" zet een focusfilter alleen voor die tab opzij (`allowedReasons`).
- **Links van buiten**: `BrowserWorkspace.clearTheWay()` sluit overzicht en panelen en stuurt `.joeToepClearTheWay`.
- **Snellere tabs**: gedeelde `WKProcessPool` en één warm webproces (`JTUseSharedProcesses`, `TabSleeper.keepOneWarm`).
- **Lege hashtag-pagina's**: `privacyShield.js` moet `Node.prototype.appendChild` aanpassen, niet `Element.prototype`; YouTube past die van Node zelf aan.
- **Meten in de simulator**: `SIMCTL_CHILD_JT_EVAL=<bestand.js>` draait een script na elke pagina (alleen DEBUG).
- **UI-tests op deze Mac**: runner en testapp starten opgeschort en worden niet hervat; stuur ze `kill -CONT`. Oorzaak onbekend.
- **Overzicht (iPhone)**: `Models/OverviewMath.swift` (formules) en `Views/PhoneOverview.swift`. De pagina is een losse laag ("held") met een live spiegel (`_UIPortalView`, terugval op een foto). `finish()` ruimt altijd alles op. Alleen `showTabGrid` veranderen is genoeg; `gridChanged` start de vlucht. Weggelaten: vaag raster en buurtabs tijdens het vegen.
- **Robottests**: `JoeToepUITests/V341PhoneTests.swift` (eigen webserver, vergelijkt ook echte beeldpunten). Op Tijns Mac startten de testrunner en de app in stand "T" (gepauzeerd); `kill -CONT` op beide hielp. Op GitHub speelt dat niet.
- **Les**: `end(after:)` in `PhoneOverview` hoogt `serial` op. Vergelijk in zo'n blok dus nooit met een eerder bewaard nummer; daardoor bleef de zwevende laag eens over de pagina liggen.

## V34.2 (61) — 25-12-2026
- **Aanpak**: vijf agents (iPhone-tabs, iPhone-media, Mac, webscripts, opslag/sync) plus een nakijkronde. Elke fout is eerst in een test rood gemaakt. 34.1 is niet apart uitgebracht: hij zit in 34.2.
- **Nieuwe tests**: Mac/logica `V342CoreTests`, `V342MacTests` (4 klassen), `V342StorageTests` (o.a. drie apparaten die door elkaar synchroniseren), `V342LogicTests`, `V342InterruptionTests`, `V342LinkCleaningTests`, `V342PageNumberTests`, `V342MediaTests`; scripts `test_v342_scripts.cjs`, `test_v342_media.cjs`; iPhone `V342PhoneTests` en `V342MediaTests` (UI) op `V341Robot` (eigen webserver, echte vingers).
- **Navigatie** (`WebSession`): `navigatingAway` gaat ook uit als de pagina blijft (`stayedOnPage`): terug binnen YouTube is geen nieuwe pagina. `resumePoint(for:)` geldt alleen voor de video zelf.
- **Oudere WebKit** (t/m 26, dus ook iPadOS 17): een geweigerde poort geeft géén fout maar een vastgelegde `about:blank`. `didCommit` vangt dat op. GitHub test met Xcode 26.6, deze Mac met 27: verschillen tussen die twee zijn echt.
- **Tabgroepen en gesloten tabs** zijn van alle vensters samen (`TabGroupStore.didChange`, `closedTabs` naar vensters met dezelfde store).
- **Lezen van opslag** gaat via `SafeDecode`: één kapot onderdeel valt weg, de rest blijft. **Adressen** via `AddressRules` (nooit `queryItems` terugschrijven: dat verandert %2B en %2F).
- **Mac-tests nooit rechtstreeks met `xcodebuild` op Tijns Mac**: zelfde bundel-id = zelfde opslag als de echte app. Gebruik een eigen id (xcconfig met `PRODUCT_BUNDLE_IDENTIFIER = nl.tijn.JoeToepMacTest`). `WidgetShared.isTesting` houdt de gedeelde widgetmap dicht en `FileDownloads.testFolder` de map Downloads.
- **Vegen over de balk** (`PhoneBar`): "stilgehouden" meten met `value.time` van het gebaar, nooit met `Date()`; is de hoofddraad druk, dan lijkt een snelle veeg anders stilstand. In `onEnded` eerst de laatste stand doorgeven.
- **Minispeler** (`PhoneNowPlaying`): PiP-stand rechtstreeks aan de tab vragen; `PlayingTabs.inPiP` loopt één beeld achter.
- **Voorproefjes van YouTube's startpagina** zijn geen afspelende video: zelfde regel in `playerBridge.js` (`isFeedPreview`) en `MediaHub.probeScript`.
- **Robottests**: XCUITest ziet ook verborgen tabs (`accessibilityHidden`); lees `debug.state` van de zichtbare tab. De eerste start na installeren krijgt soms de testinstellingen niet mee; `nogEensAlsDatMoet` start dan opnieuw.
- **Mediatests op GitHub**: de eerste tabwissel na een film duurde daar 7 tot 18 s (lokaal 1,5 s). Gemeten met `sample` en het WebKit-logboek: `GPUProcessProxy::didBecomeUnresponsive`, dus WebKits grafische proces op een virtuele Mac zonder geluids- en videokaart, niet JoeToep. Daarom `naFilm` = 30 s in `V342MediaTests`.
- **V34.2.1 (62)**: de laatste tab sluiten (`close`, `closeFromBack`) gaat via `goHomeInsteadOfClosing()`: eerst alles stil, dan pas naar de startpagina. Testen met `-testHomeV3421 http://192.0.2.1/` (alleen DEBUG): een startpagina die nooit antwoordt. Een losse XCTest kan dit niet controleren, want WebKit speelt zonder zichtbaar venster niets af.
- **Bekende grens**: loopt de klok van een apparaat minuten voor, dan kan een net gesloten tab op alle apparaten terugkomen ("nieuwste wint").
- **Schijf**: houd minstens 3 GB vrij; een bouwmap is 0,5–0,8 GB.

## V34.3.1 (64) — 25-12-2026

- **`AppleSpeech` vertrouwt niet op `isSpeaking`/`isPaused`** maar houdt zelf een `Phase` bij: pas na `didStart`/`didContinue` heeft pauzeren effect; daarvoor (en na een pauze) krijgt hij een nieuwe `AVSpeechSynthesizer`. Gevonden doordat GitHub's trage Mac bleef hangen; tests met de echte stem: `testTheRealVoiceNeverGetsStuck` en `testPauseIsReallyQuietAndNextSkipsTheOldLine`.
- **iPhone-tests op GitHub**: lees meerdere elementen in één `app.snapshot()`; element voor element gaat op een trage machine mis als er net iets verdwijnt. "Ongedaan maken" staat er 6 s; de tests rekken dat op met `-testUndoSecondsV343`, want één blik duurde daar soms 7 s.
- **Bediening op elke site**: `WebSession.control(_:elsewhere:)` kiest tussen `JoeToepControls` (`playbackControls.js`, bestaat alleen op YouTube) en `JoeToepCreator` (`creatorTools.js`, elke site: `toggle`, `skip`, `speed`, `speedBy`, `speedStep`). De app krijgt alleen berichten van YouTube: op andere sites is `isPlaying` altijd `false`. Vraag het daar dus niet, maar geef de opdracht gewoon.
- **Snelheid**: `playbackControls.js` → `rateNow()` leest de video zelf; YouTube's `getPlaybackRate()` blijft tussen 0,25 en 2. `playerBridge.js` meldt `rate` (0,1–4, dus geen doorgespoelde reclame). `WebSession.askRate`: alleen het antwoord op de laatste vraag telt.
- **Schermtests** (`V3431ScreenTests`, Mac): bouwt elk scherm en elke instellingenpagina op in een onzichtbaar venster, licht en donker, en kijkt of er iets staat en of het daarna stil is. Plaatjes bekijken: `TEST_RUNNER_JT_PLATEN=1`, daarna `xcrun xcresulttool export attachments`. Glas-effecten staan niet op die plaatjes.
- **Echte video in een Mac-test** kan wel (V34.2.1 hieronder zei van niet): zet de webweergave in een klein venster dat echt in beeld is (`V3431ControlTests.site`), en gebruik een `blob:`-adres. In een `data:`-adres kan WebKit niet spoelen.
- **Gestopt webproces**: zichtbare tab = twee keer vanzelf herladen, daarna uitleg (`PageProblem.stopped`, `WebSession.explainStopped`). Verborgen tab = wachten tot je kijkt (`needsProcessRecovery`). Getest in `V3431RecoveryTests` met `JTRestartWebContent`; `kill()` mag niet vanuit de sandbox en `_killWebContentProcess` meldt niets.
- **GitHub's Mac heeft geen videokaart**: WebKits videoproces loopt daar soms vast ("GPUProcess … became unresponsive" in `test.log`). Dan duurt één blik van de robot 10–40 s, of WebKit sluit alle pagina's tegelijk. Daarom hebben de Mac-tests daar nu ook één herkansing, en telt `blijft` in `V342MediaTests` altijd af als de stand klopt. Kijk bij een rode test eerst naar die regel in het logboek.
- **Mac-tests met het beeldscherm uit**: macOS maakt animaties dan niet af (`NSAnimation _runBlocking`); na zo'n 64 vensters staat elke achtergrondtaak in het testproces stil. `V3431ScreenTests` slaat zichzelf dan over. Zie je "skipped", draai ze dan nog eens met het scherm aan.
- **`testBalkVerdwijntTijdens…` pas bij de tweede poging goed op GitHub**: de balk verbergt zich daar na 4 s, en op een trage Mac landt de testvinger soms later. Dan scrolt hij de pagina (foto "vast" laat geen verkleinde pagina zien) of vindt hij de balk niet ("point.x != INFINITY"). Dat ligt aan de test, niet aan de app.
- **Valkuil**: het nagemaakte video-id `aaaaaaaaaaa` heeft bij SponsorBlock een echte intro van 5 s. Zet SponsorBlock uit in zulke tests.
- **Scripttests**: `test_v3431_scripts.cjs` gebruikt de nagebootste pagina en video uit `test_v342_scripts.cjs`.
- **Nog niet op een echt toestel geprobeerd**: de nieuwe Watch-opdrachten (snelheid, spoelen, pauze buiten YouTube).

## V34.3 (63) — 25-12-2026
- **Voor later**: regels in `Models/LaterList.swift` (alleen Foundation), opslag in `BrowserLibrary` (`laterV343`), handelingen in `BrowserWorkspace` (`saveForLater`, `openLater`, `videoFinished`). Vergelijken via `BrowserLibrary.sameLater`: bij YouTube telt de video, ook bij `youtu.be`.
- **Volgende afspelen**: `playerBridge.js` meldt `finished`; `WebSession.confirmFinished()` vraagt 1,2 s later na of de video echt uit is (herhalen, reclame). In `playerBridge.js` mogen geen timers staan: `validate_project.py` en `test_bridge.mjs` keuren dat af.
- **Leesweergave**: `Resources/reader.js` (afgeschermde wereld, opmaak via `adoptedStyleSheets` zodat een strenge CSP niets tegenhoudt), knoppen in `Views/ReaderBar.swift`. `isReaderActive` gaat uit bij `didCommit`, niet bij `didFinish`: wie hem tijdens het laden opende, raakte anders de knoppen kwijt.
- **Voorlezen**: `Support/ReaderVoice.swift`, één stem voor de hele app. `token` herkent antwoorden van een afgebroken opdracht. Tests gebruiken een stille `SpeechEngine`; robottests starten met `-testQuietVoiceV343 YES`. JoeToep zet de audiosessie niet zelf aan; dat doet `AVSpeechSynthesizer`.
- **Ongedaan maken**: `BrowserWorkspace.undoable { … }` geeft een `ClosedBatch`, `restore` zet alles op zijn oude plek. Meer achter elkaar: laatste eerst terugzetten. `close([BrowserTab])` maakt eerst een lege tab als je alles sluit; anders is de laatste niet terug te halen.
- **Tests**: `V343LogicTests` (ook Linux), `V343FeatureTests` (Mac), `test_v343_reader.cjs`, `V343PhoneTests` (robot, eigen deel "lezen" op GitHub).
- **Simulator**: "Application failed preflight checks" bij het starten van een robottest = de simulator hangt; `simctl shutdown` en `boot` helpt.
- **Gebaren in het tab-overzicht**: kaart en Space-veeg kunnen allebei beginnen; `pager.cardSwiping` wint ook als het later komt (`TabGrid`). De achtergrond vangt tikken op, anders komen ze bij `PhoneBar` eronder terecht.
- **XCUITest**: ziet ook knoppen in verborgen tabs (gebruik `isHittable`), en tikt soms in een hoek van een knop als er iets onder ligt (`tik(_:)` in `V343PhoneTests` tikt in het midden).
- **Voorproefjes van YouTube**: `WebSession.holdsPreviews` → `JoeToepMedia.holdPreviews` in `mediaCompatibility.js` (`playerBridge.js` mag zelf niets afspelen of pauzeren). Een `<video>` die geen "afspelen" is (`isFeedPreview`) wordt door `pauseForTabSwitch` niet geraakt; daar is dit voor. Gevonden doordat XCUITest een minuut op "idle" bleef wachten: dat is een teken dat er iets blijft bewegen. Getest met `test_v343_previews.cjs` en op echt YouTube.
- **Nog niet op een echt toestel geprobeerd**: voorlezen met AirPods, op het vergrendelscherm en bij een telefoontje.

## V34.4 (65) — 26-12-2026
- **Eén functielijst: `Models/BrowserAction.swift`** (alleen Foundation, getest op Linux). Naam, symbool, sneltoets, zoekwoorden, "aan"-naam, en wanneer een functie bestaat (`isOffered`) of iets kan (`isAvailable`). Een nieuwe functie = één regel hier plus één `case` in `BrowserAction.run` (`Views/BrowserActionMenu.swift`). Dan staat hij vanzelf in het ⋯-menu, het iPhone-menu en de zoekbalk; alleen in de menubalk zet je zelf `item(.naam)`.
- `ActionContext(workspace)` = de stand van de tab die je ziet. `ActionButton` = een menuregel, `MoreMenuContent` = het ⋯-menu op de Mac/iPad, `PhoneMenu` = de iPhone. Beide lopen over `BrowserAction.groups`.
- **Sleep geen `WorkspaceActions` de werkruimte in** (kringverwijzing). Instellingen, bibliotheek, zijbalk en nieuw venster gaan via een bericht met het venster als `object`; zoeken op de pagina via `workspace.findRequests`.
- `Models/SettingDevices.swift`: welke instelling hoort bij welk apparaat. `SettingToggle` verbergt zichzelf, `SettingHelp.search` filtert. `Scripts/check_settings_search.py` vergelijkt de lijsten met de `#if`-blokken.
- **`Scripts/check_consistency.py`** (hangt aan `validate_project.py`): geen eigen naam voor een functie uit de lijst, elk SF Symbol bestaat op iOS 17/macOS 14, Brits Engels. Nieuw symbool gebruikt? Op een Mac `--update` draaien; hij weigert symbolen die te nieuw zijn.
- Het venster waar je in klikt is nu meteen `BrowserWorkspace.active` (`WindowCloseObserver.onKey`).
- `SettingDevices.phoneTexts`: uitleg die op de iPhone anders luidt (geen toetsen, geen zijbalk). Een nieuwe uitleg met ⌘ of "sidebar" hoort daar ook een iPhone-versie te krijgen; `testInstellingenPassenBijDeIPhone` loopt alle pagina's na.
- `WebSession.siteMedia`: `linkBridge.js` meldt op elke site één keer dat er iets met geluid speelt (`siteMedia`), daarom staat Media ook buiten YouTube in het menu. Reset in `didCommit`. Test: `Scripts/test_v344_scripts.cjs`.
- `DownloadsView` is de lijst (instellingen), `DownloadsSheet` hetzelfde als los venster met "Done".
- Tests: `V344LogicTests` (Linux en Mac), `V344MacTests` (elke functie echt uitgevoerd, de echte menubalk uitgelezen), `V344PhoneTests` (GitHub-deel "menu"). Niet uitgevoerd in tests: afdrukken en PDF op de Mac (macOS-venster), standaardbrowser, Spotify, Pause Everything op de Mac.
- Testrobot en toetsenbord: op de simulator komt het toetsenbord soms in twee stappen omhoog, dus wacht tot een knop stilstaat voor je tikt (`hernoem` in `V344PhoneTests`). Tik nooit rechtsonder terwijl een kaart met toetsenbord sluit: daar zit de microfoontoets, en dan houdt iOS de kaart open.
- Simulator lokaal: vlak na een herstart van de Mac zet het systeem soms de app zelf stil (status `T`, zwart scherm, "kAXErrorServerNotFound"). `kill -CONT` helpt; geen fout van JoeToep.
