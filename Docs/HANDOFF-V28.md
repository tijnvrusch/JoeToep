# Overdracht na V27.0 (27.0.0, build 41)

## Nieuw in V27
- **Zoeken in de instellingen**: `SettingsFocus`, `.settingAnchor(title)` en `SettingsFocusPage` (in `Views/SettingHelp.swift`). Een zoekresultaat opent de pagina, scrolt naar de instelling en laat hem oplichten. Nieuwe instellingen: `.settingAnchor("Exacte titel")` toevoegen, en dezelfde titel in `SettingHelp`.
- **Batterij- en prestatieprofielen**: de pure logica staat in `Models/PowerProfile.swift` (ook getest op Linux), de toepassing in `Support/PowerManager.swift`, de pagina in `Views/PowerSettings.swift`. Het profiel werkt door op:
  - `WebSession.effectiveQuality` (videoplafond)
  - `Motion.off` (animaties)
  - `AudioVisualizer`
  - `WidgetBridge.keepAliveInBackground` (wakker-blijftijd)
  - `BrowserWorkspace.pauseHiddenTabsForBackground` (alleen iOS)
- **Automatisch opnieuw bouwen**: `Scripts/auto_rebuild_eifoon.sh` en `Scripts/install_auto_rebuild.sh`. De launchd-taak is `nl.tijn.joetoep.autorebuild`. Log: `~/Library/Logs/JoeToep-AutoBuild.log`.
- **Bugfix**: dubbele Space-namen en apparaten in het commandopalet.

## Nog handmatig te controleren
1. **Mac › Instellingen**: zoek op "visualizer" en klik op een resultaat. De pagina moet openen, naar de instelling scrollen en hem laten oplichten. Doe hetzelfde met "Power profile".
2. **iPhone › Battery & performance**: kies Ultra saver en speel een video af. Die moet op 480p blijven. Zet de app weg terwijl er een tweede tab speelt: alleen de zichtbare tab mag doorspelen.
3. **Automatisch herbouwen**: na een push naar `main` moet de eiFoon binnen 3 uur een nieuwe build krijgen. Controleer dat met `--status`.
4. **Nog niet in V27 getest**: Peek, de iPad, de Watch en de Live Activity. Volg de checklist in `HANDOFF-V27.md`.
