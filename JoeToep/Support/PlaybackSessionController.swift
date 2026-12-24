#if os(iOS)
import AVFAudio
import Foundation

@MainActor
final class PlaybackSessionController {
    var onInterruption: ((Bool, Bool) -> Void)?
    private var playing = false
    private var startedAt: Date?
    private var ignoring = false
    /// V33: loopt er nu een alarm of telefoontje, en wanneer was de laatste? (Voor de overdracht tussen apparaten.)
    private(set) static var isInterrupted = false
    private(set) static var lastInterruption: Date?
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
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated { AudioLog.route(reason: raw); self?.reviewHold() }
        })
    }
    // MARK: V31.1 — geen luidspreker terwijl je AirPods op hebt
    /// V31 activeerde de audio vooraf. Metingen op de iPhone: dat bracht de AirPods niet op tijd, en WebKit onderbrak die
    /// sessie bij elke start, wat JoeToep als telefoontje zag → korte pauze. JoeToep activeert nu nooit meer zelf.
    private static var memory = HeadphoneMemory(lastSeen: UserDefaults.standard.object(forKey: "headphonesSeenV311") as? Date)
    /// Dempt of ontdempt de pagina (WebSession regelt het echte geluid).
    var setHold: ((Bool) -> Void)?
    private var armed = false { didSet { if armed != oldValue { setHold?(armed) } } }
    private var onPlaybackPage = false
    private var holdTask: Task<Void, Never>?
    static var outputs: [String] { AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue) }
    static var route: String { outputs.joined(separator: "+") }

    /// Opnieuw beoordelen: bij een andere pagina, pauze, routewissel of terugkeer in de app.
    func reviewHold(isPlaybackPage: Bool? = nil) {
        if let isPlaybackPage { onPlaybackPage = isPlaybackPage }
        Self.memory.note(outputs: Self.outputs)
        if Self.memory.lastSeen != UserDefaults.standard.object(forKey: "headphonesSeenV311") as? Date { UserDefaults.standard.set(Self.memory.lastSeen, forKey: "headphonesSeenV311") }
        let wanted = onPlaybackPage && Self.memory.shouldHold(outputs: Self.outputs)
        if playing {
            // Tijdens het spelen nooit alsnog stil maken (AirPods uit = gewoon doorspelen); wel loslaten zodra het kan.
            if armed && !wanted { release("headphones") }
        } else { armed = wanted }
    }
    private func startHoldTimer() {
        guard armed, holdTask == nil else { return }
        AudioLog.add("hold start")
        holdTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(HeadphoneMemory.maxHold))
            guard let self, !Task.isCancelled, self.armed else { return }
            Self.memory.missed(); UserDefaults.standard.removeObject(forKey: "headphonesSeenV311")
            self.release("timeout")
        }
    }
    private func release(_ why: String) {
        holdTask?.cancel(); holdTask = nil
        guard armed else { return }
        armed = false
        AudioLog.add("hold end: " + why + " route=" + Self.route)
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        holdTask?.cancel()
    }
    func notePlayback(_ isPlaying: Bool, audible: Bool = true) {
        if isPlaying != playing { AudioLog.add((isPlaying ? "play" : "pause") + " route=" + Self.route) }
        playing = isPlaying
        if isPlaying { startedAt = startedAt ?? Date(); if audible { startHoldTimer() } } else { startedAt = nil; holdTask?.cancel(); holdTask = nil; reviewHold() }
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
            // V31.1: vlak na de start is dit WebKit's eigen sessie die de onze aflost, geen telefoontje.
            if let startedAt, Date().timeIntervalSince(startedAt) < 1.5 { ignoring = true; return }
            Self.isInterrupted = true; Self.lastInterruption = Date()   // V33
            onInterruption?(true, false)
        case .ended:
            if ignoring { ignoring = false; return }
            Self.isInterrupted = false; Self.lastInterruption = Date()   // V33
            let rawOptions = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            // V31.1: niet zelf activeren: WebKit beheert het geluid, en een tweede actieve sessie lokt onderbrekingen uit.
            onInterruption?(false, AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume))
        @unknown default: break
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
    static let isInterrupted = false, lastInterruption: Date? = nil   // V33
    var onInterruption: ((Bool, Bool) -> Void)?
    func notePlayback(_ isPlaying: Bool, audible: Bool = true) {}
    func prepareForPictureInPicture() {}
    func reviewHold(isPlaybackPage: Bool? = nil) {}
}
#endif
