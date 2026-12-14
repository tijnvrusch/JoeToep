#if os(iOS)
import AVFAudio
import Foundation

@MainActor
final class PlaybackSessionController {
    var onInterruption: ((Bool, Bool) -> Void)?
    private var playing = false
    private var resumeAfterInterruption = false
    private var observers: [NSObjectProtocol] = []
    init() {
        // Configure BEFORE constructing WKWebView. Do not change category on its play event.
        configureCategory()
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in self?.interrupted(notification) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.configureCategory()
                // V29.3.2: na een reset van de mediadiensten opnieuw activeren als er iets speelde,
                // anders bleef het geluid op de luidspreker hangen tot een herstart van de app.
            }
        })
        // V29.3.2: AirPods (of andere koptelefoon) verbonden terwijl JoeToep al geluid had: route controleren.
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                if reason == .newDeviceAvailable || reason == .routeConfigurationChange || reason == .categoryChange {
                    self?.checkRoute(reason: "route change \(raw)")
                }
            }
        })
    }
    /// V29.3.2: speelt JoeToep via de iPhone-luidspreker terwijl een koptelefoon/AirPods verbonden zijn?
    /// Dan de sessie opnieuw instellen en activeren zodat iOS de route opnieuw kiest. Alleen als het
    /// geluid nú op de luidspreker zit, want her-activeren kan een heel korte hapering geven.
    func checkRoute(reason: String) {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(\.portType)
        lastRoute = outputs.map(\.rawValue).joined(separator: ",") + " (" + reason + ")"
        guard outputs.contains(.builtInSpeaker) || outputs.isEmpty else { return }
        // V30: alleen de categorie controleren, NOOIT zelf activeren: een activering vanuit de app
        // onderbrak WebKit's eigen audiosessie, waardoor video's na een paar seconden pauzeerden.
        configureCategory()
    }
    /// V29.3.3: audiosessie vooraf activeren (video-pagina geladen, geluid nog niet gestart), zodat
    /// AirPods al naar de iPhone wisselen vóór het eerste geluid.
    func prewarm() {}   // V30: uitgeschakeld (pauzeerde video's), zie checkRoute
    /// V29.3.2: laatste route (voor diagnose).
    private(set) var lastRoute = ""

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    func notePlayback(_ isPlaying: Bool) { playing = isPlaying }
    func prepareForPictureInPicture() {
        // WebKit owns activation. Re-activating an already playing session causes a gap.
    }
    /// Stelt de "audiosessie" van iOS/iPadOS in: hoe het systeem het geluid van JoeToep behandelt.
    ///
    /// V17 — Ruimtelijke audio (spatial audio) met AirPods Pro 3:
    ///  • categorie `.playback` = geluid blijft spelen met het stilteknopje aan en op de achtergrond;
    ///  • modus `.moviePlayback` = "dit is film/video". Precies deze modus zet iOS aan om stereo
    ///    ruimtelijk te maken ("Spatialize Stereo") en hoofdbeweging te volgen (head tracking)
    ///    met AirPods Pro / Max;
    ///  • `setSupportsMultichannelContent(true)` = meerkanaals geluid (5.1 / Dolby Atmos) wordt
    ///    niet naar stereo teruggemixt maar in zijn geheel naar de AirPods gestuurd;
    ///  • `.longFormVideo` = AirPlay en "Doorgaan op ander apparaat" behandelen het als video.
    /// Met de instelling uit gebruiken we modus `.default`: gewoon stereo, zonder ruimtelijk effect.
    private func configureCategory() {
        let session = AVAudioSession.sharedInstance()
        // Leest de instelling direct uit UserDefaults (standaard aan).
        let spatial = UserDefaults.standard.object(forKey: "spatialAudioV17") as? Bool ?? true
        let mode: AVAudioSession.Mode = spatial ? .moviePlayback : .default
        // Alleen iets veranderen als het nog niet goed staat (een wijziging kost een hapering).
        // V29.3.2: route-beleid `.default` i.p.v. `.longFormVideo`. Met long-form volgde JoeToep de gedeelde
        // "lange-video-route" van het systeem; na het (opnieuw) verbinden van AirPods (automatisch wisselen
        // tussen apparaten) bleef die soms op de iPhone-luidspreker staan tot je de app herstartte.
        // Met `.default` kiest iOS gewoon het nieuwste apparaat (je AirPods), zoals bij andere apps.
        if session.category != .playback || session.mode != mode || session.routeSharingPolicy != .default || !session.categoryOptions.isEmpty {
            do { try session.setCategory(.playback, mode: mode, policy: .default, options: []) }
            catch { /* WebKit owns activation; a future user gesture can activate it. */ }
        }
        // Meerkanaals doorgeven voor Dolby Atmos / 5.1 naar AirPods (bestaat sinds iOS 15).
        try? session.setSupportsMultichannelContent(spatial)
    }
    /// V17: opnieuw instellen nadat de gebruiker de instelling "Ruimtelijke audio" wijzigt.
    func refreshSpatialAudio() { configureCategory() }
    private func interrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = playing
            onInterruption?(true, false)
        case .ended:
            let rawOptions = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let canResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
            if resumeAfterInterruption && canResume {
                // Restore audio eligibility, never force a paused video to start.
                try? AVAudioSession.sharedInstance().setActive(true)
            }
            resumeAfterInterruption = false
            onInterruption?(false, canResume)
        @unknown default: resumeAfterInterruption = false
        }
    }
}
#else
import Foundation
@MainActor
final class PlaybackSessionController {
    var onInterruption: ((Bool, Bool) -> Void)?
    func notePlayback(_ isPlaying: Bool) {}
    func prepareForPictureInPicture() {}
    func checkRoute(reason: String) {}
    func prewarm() {}
}
#endif
