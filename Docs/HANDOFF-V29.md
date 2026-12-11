# Overdracht na V28.0 (28.0.0, build 43)

## Nieuw in V28
- **Directe fullscreen (Mac)**: `Resources/instantFullscreen.js` (pagina: Fullscreen-API nagebouwd met de top layer/popover) en `Support/MacInstantFullscreen.swift` (randloos venster op het niveau net boven de menubalk). Koppeling in `WebSession`: gebeurtenis `instantFullscreen`. De bridge-wereld ziet fullscreen alleen via `html[data-joetoep-instantfs]` en `[data-joetoep-fs]`. Iframes gebruiken WebKit's eigen fullscreen.
- **Ruimte**: `Design/Air.swift` (sleutels en schaal), `SidebarBackdrop`, zwevende pagina in `PlayerShellView.content`. Overlay: `FittingHeight` in `CommandBar.swift`.
- **Ctrl-Tab-overzicht**: `Views/TabSwitcher.swift`, toestand `switcher` in `BrowserWorkspace`.
- **YouTube donker**: `Models/YouTubeTheme.swift` (PREF-cookie, f6-vlag 0x400).
- **Zoeken in instellingen**: `Scripts/check_settings_search.py` (draait mee met `npm test`): elke instelling in `SettingHelp` moet een `.settingAnchor` hebben op de pagina waar hij naar verwijst.

## Testen
- Fullscreen binnen een macOS-Space (schakelt echt van Space): `TEST_RUNNER_JOETOEP_SPACE_TEST=1 xcodebuild test … -only-testing:JoeToepTests/V28SpaceFullscreenTests`.

## Nog door Tijn te controleren
1. Fullscreen met F, dubbelklik en Esc, in een gewoon venster en in macOS-fullscreen, ook op de BenQ en de HP.
2. Fullscreen → ⌘-Tab naar een andere app (automatische PiP): het zwarte venster hoort te verdwijnen; terug naar JoeToep: fullscreen hoort terug te komen. Deze herstelling is na het bouwen niet meer in de echte app bekeken.
3. Een video op een andere site (Vimeo, Twitch) en een ingesloten video in fullscreen.
4. Op YouTube (ingelogd) ontbreekt het duimpje in de like-knop; uitgelogd is het er wel. Oorzaak nog onbekend.
5. iPhone: overlay van een nieuw tabblad en de knoppen.
