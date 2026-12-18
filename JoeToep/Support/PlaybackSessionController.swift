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
            }
        })
        // V31: routewissels alleen nog vastleggen. Ingrijpen (categorie opnieuw zetten) hielp niet en kon haperen.
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated { AudioLog.route(reason: raw) }
        })
    }
    // MARK: V31 — AirPods vóór het eerste geluid
    /// Alle tabs delen één audiosessie: welke tabs spelen nu?
    private static var playingTabs: Set<ObjectIdentifier> = []
    private static var warmed = false
    private static var lastWarm = Date.distantPast
    static var anyTabPlaying: Bool { !playingTabs.isEmpty }
    /// Video-pagina opent (geluid nog niet gestart): sessie alvast activeren, zodat AirPods nu al wisselen.
    func prewarm(isPlaybackPage: Bool, visible: Bool, appActive: Bool) {
        guard UserDefaults.standard.object(forKey: "audioPrewarmV31") as? Bool ?? true else { return }
        let session = AVAudioSession.sharedInstance()
        guard AudioPolicy.shouldPrewarm(isPlaybackPage: isPlaybackPage, visible: visible, appActive: appActive,
                                        anyTabPlaying: Self.anyTabPlaying, otherAudio: session.isOtherAudioPlaying,
                                        sinceLast: Date().timeIntervalSince(Self.lastWarm)) else { return }
        Self.lastWarm = Date()
        configureCategory()
        // Activeren kan even duren (Bluetooth): niet op de hoofdthread, anders hapert de interface.
        DispatchQueue.global(qos: .userInitiated).async {
            var result = "ok"
            do { try AVAudioSession.sharedInstance().setActive(true) } catch { result = error.localizedDescription }
            Task { @MainActor in Self.warmed = result == "ok"; AudioLog.add("prewarm " + result + " route=" + Self.route) }
        }
    }
    /// App naar de achtergrond en er speelt niets: sessie loslaten, zodat andere apps hun gang kunnen gaan.
    func releaseIfIdle(inPiP: Bool, appActive: Bool) {
        guard AudioPolicy.shouldRelease(warmed: Self.warmed, anyTabPlaying: Self.anyTabPlaying, inPiP: inPiP, appActive: appActive) else { return }
        Self.warmed = false
        DispatchQueue.global(qos: .utility).async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        AudioLog.add("released")
    }
    static var route: String { AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        let id = ObjectIdentifier(self)
        Task { @MainActor in Self.playingTabs.remove(id) }
    }
    func notePlayback(_ isPlaying: Bool) {
        if isPlaying != playing { AudioLog.add((isPlaying ? "play" : "pause") + " route=" + Self.route) }
        playing = isPlaying
        if isPlaying { Self.playingTabs.insert(ObjectIdentifier(self)) } else { Self.playingTabs.remove(ObjectIdentifier(self)) }
    }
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
        AudioLog.add("interruption \(raw) playing=\(playing)")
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
/// V31: audiologboek in de map Caches van de app (`audio-log.txt`), te lezen als er iets misgaat met geluid.
@MainActor
enum AudioLog {
    private static var log = RingLog()
    private static var lastRoute = ""
    private static var pending = false
    static func add(_ line: String) {
        log.add(line)
        #if DEBUG
        NSLog("V31Audio %@", line)
        #endif
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                pending = false
                let text = log.lines.joined(separator: "\n")
                DispatchQueue.global(qos: .utility).async {
                    guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
                    try? text.write(to: dir.appendingPathComponent("audio-log.txt"), atomically: true, encoding: .utf8)
                }
            }
        }
    }
    /// Elke tab luistert mee: één regel per echte wissel.
    static func route(reason: UInt) {
        let line = "route reason=\(reason) now=\(PlaybackSessionController.route)"
        guard line != lastRoute else { return }
        lastRoute = line; add(line)
    }
}
#else
import Foundation
@MainActor
final class PlaybackSessionController {
    var onInterruption: ((Bool, Bool) -> Void)?
    func notePlayback(_ isPlaying: Bool) {}
    func prepareForPictureInPicture() {}
    func prewarm(isPlaybackPage: Bool, visible: Bool, appActive: Bool) {}
    func releaseIfIdle(inPiP: Bool, appActive: Bool) {}
}
#endif
