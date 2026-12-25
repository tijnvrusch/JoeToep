// V34.3 — Voorlezen: de leesweergave alinea voor alinea laten uitspreken, met de stemmen van Apple (op het apparaat zelf).
// Eén tegelijk voor de hele app. Loopt door als je van tab wisselt of je scherm vergrendelt; "Pause Everything", de slaaptimer
// en een video die begint zetten hem stil.
import AVFoundation
import MediaPlayer
import NaturalLanguage

/// Wat een spraakmotor moet kunnen; in tests vervangen door een stille.
@MainActor protocol SpeechEngine: AnyObject {
    /// `token` hoort bij de opdracht: antwoorden van een afgebroken opdracht zijn zo te herkennen.
    var finished: ((_ token: Int) -> Void)? { get set }
    var progressed: ((_ token: Int, _ offset: Int) -> Void)? { get set }
    func speak(_ text: String, token: Int, rate: Float, language: String?)
    func pause()
    /// false = er viel niets te hervatten.
    func resume() -> Bool
    func stop()
}

@MainActor final class AppleSpeech: NSObject, SpeechEngine, AVSpeechSynthesizerDelegate {
    var finished: ((Int) -> Void)?
    var progressed: ((Int, Int) -> Void)?
    private final class Line: AVSpeechUtterance { var token = 0 }
    private lazy var synthesizer = fresh()
    /// Zelf bijgehouden: wat Apple's stem over zichzelf zegt (`isSpeaking`, `isPaused`) loopt vlak na een knop achter. Vertrouw je daarop,
    /// dan lijkt "ga verder" soms te lukken terwijl het stil blijft, en praat hij door als je pauzeert net als een alinea begint.
    private enum Phase { case quiet, waiting, talking, paused }
    private var phase = Phase.quiet, current = 0
    private var voices: [String: AVSpeechSynthesisVoice] = [:]

    func speak(_ text: String, token: Int, rate: Float, language: String?) {
        let line = Line(string: text)
        line.token = token; line.rate = rate; line.postUtteranceDelay = 0.22
        if let language { line.voice = voice(language) }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "testQuietVoiceV343") { line.volume = 0 }   // de robottests praten niet hardop
        #endif
        current = token; phase = .waiting; synthesizer.speak(line)
    }
    func pause() {
        switch phase {
        case .talking: if synthesizer.pauseSpeaking(at: .immediate) { phase = .paused } else { replace() }
        case .waiting: replace()   // nog niet (weer) begonnen: pauzeren heeft dan geen effect
        case .quiet, .paused: break
        }
    }
    func resume() -> Bool {
        guard phase == .paused, synthesizer.continueSpeaking() else { return false }
        phase = .waiting; return true
    }
    func stop() {
        switch phase {
        case .quiet: break
        case .talking: synthesizer.stopSpeaking(at: .immediate); phase = .quiet
        case .waiting, .paused: replace()
        }
    }
    /// Begin met een schone stem; die kan niets meer van de vorige keer onthouden.
    private func replace() { synthesizer.stopSpeaking(at: .immediate); synthesizer = fresh(); phase = .quiet }
    private func fresh() -> AVSpeechSynthesizer { let s = AVSpeechSynthesizer(); s.delegate = self; return s }

    /// De beste stem die je voor deze taal hebt staan (een gedownloade betere stem gaat voor).
    private func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        if let known = voices[language] { return known }
        let all = AVSpeechSynthesisVoice.speechVoices()
        guard let code = ReadAloud.voiceLanguage(for: language, preferred: Locale.preferredLanguages, available: all.map(\.language)) else { return nil }
        let better = all.filter { $0.language == code && $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue }
        let pick = better ?? AVSpeechSynthesisVoice(language: code)
        voices[language] = pick
        return pick
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let token = (utterance as? Line)?.token ?? -1
        Task { @MainActor [weak self] in
            if let self, token == self.current { self.phase = .quiet }
            self?.finished?(token)
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { reallyTalking(synthesizer, utterance) }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) { reallyTalking(synthesizer, utterance) }
    nonisolated private func reallyTalking(_ synthesizer: AVSpeechSynthesizer, _ utterance: AVSpeechUtterance) {
        let token = (utterance as? Line)?.token ?? -1
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.quietIfNeeded(synthesizer)
            if synthesizer === self.synthesizer, token == self.current, self.phase == .waiting { self.phase = .talking }
        }
    }
    /// Vlak na "verder" luistert een stem soms niet naar stop of pauze. Hoor je hem dan toch, dan krijgt hij het meteen nog een keer.
    private func quietIfNeeded(_ talking: AVSpeechSynthesizer) {
        if talking !== synthesizer { talking.stopSpeaking(at: .immediate) } else if phase == .paused { talking.pauseSpeaking(at: .immediate) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let token = (utterance as? Line)?.token ?? -1, at = characterRange.location
        Task { @MainActor [weak self] in self?.quietIfNeeded(synthesizer); self?.progressed?(token, at) }
    }
}

@MainActor final class ReaderVoice: ObservableObject {
    static let shared = ReaderVoice()
    enum State: Equatable { case idle, speaking, paused }
    @Published private(set) var state = State.idle
    @Published private(set) var index = 0
    @Published private(set) var rate = ReadAloud.rate()
    private(set) var title = ""
    private(set) weak var session: WebSession?
    private(set) var parts: [String] = []
    /// Oplichten in de pagina; in tests af te luisteren.
    var mark: ((WebSession, Int) -> Void)? = { $0.markInReader($1) }
    private let engine: SpeechEngine
    private let system: Bool
    private var token = 0
    /// Hoever hij in deze alinea is: `base` tekens overgeslagen + wat de motor meldt.
    private var base = 0, offset = 0
    private var language: String?
    private var observers: [NSObjectProtocol] = []

    init(engine: SpeechEngine? = nil) {
        self.engine = engine ?? AppleSpeech(); system = engine == nil
        self.engine.finished = { [weak self] in self?.lineFinished($0) }
        self.engine.progressed = { [weak self] token, at in if let self, token == self.token { self.offset = self.base + at } }
    }
    var isActive: Bool { state != .idle }
    func reads(_ session: WebSession) -> Bool { isActive && self.session === session }

    func start(_ parts: [String], from first: Int = 0, title: String, in session: WebSession) {
        stop()
        guard !parts.isEmpty else { return }
        self.parts = parts; self.session = session; self.title = title
        language = Self.language(of: parts)
        if system { claimControls() }
        state = .speaking
        say(min(max(first, 0), parts.count - 1))
        if isActive { publish() }   // meteen, anders blijft het vergrendelscherm de hele eerste alinea leeg
    }
    func toggle() { switch state { case .speaking: pause(); case .paused: resume(); case .idle: break } }
    func pause() {
        guard state == .speaking else { return }
        engine.pause(); state = .paused; publish()
    }
    func resume() {
        guard state == .paused else { return }
        state = .speaking
        if !engine.resume() { say(index, from: offset) }   // na een telefoontje of een lange pauze kan de motor het kwijt zijn
        publish()
    }
    func stop() {
        guard isActive else { return }
        state = .idle; token += 1; engine.stop()
        if let session { mark?(session, -1) }
        session = nil; parts = []; index = 0; base = 0; offset = 0; language = nil
        releaseControls(); MediaHub.shared.voiceChanged()
    }
    func jump(to i: Int) {
        guard isActive, parts.indices.contains(i) else { return }
        state = .speaking; say(i); publish()
    }
    func skip(_ step: Int) {
        guard isActive else { return }
        // Net als bij muziek: "vorige" gaat eerst terug naar het begin van deze alinea.
        if step < 0, offset > 40 || index == 0 { jump(to: index) }
        else if index + step >= parts.count { stop() }
        else { jump(to: max(0, index + step)) }
    }
    func setRate(_ value: Double) {
        rate = value; UserDefaults.standard.set(value, forKey: ReadAloud.rateKey)
        guard isActive else { return }
        // Vanaf hetzelfde woord verder in het nieuwe tempo; op pauze blijft het stil tot je weer op play drukt.
        if state == .speaking { say(index, from: offset) } else { token += 1; engine.stop() }
        publish()
    }

    private func say(_ i: Int, from offset: Int = 0) {
        token += 1
        engine.stop()
        index = i
        let rest = ReadAloud.rest(of: parts[i], from: offset)
        base = rest.skipped; self.offset = rest.skipped
        if let session { mark?(session, i) }
        guard !rest.text.isEmpty else { lineFinished(token); return }
        engine.speak(rest.text, token: token, rate: ReadAloud.engineRate(rate), language: language)
    }
    private func lineFinished(_ finished: Int) {
        guard finished == token, state == .speaking else { return }
        guard session != nil, index + 1 < parts.count else { stop(); return }
        say(index + 1); publish()
    }
    /// De taal van de tekst zelf; wat de site opgeeft klopt vaak niet.
    static func language(of parts: [String]) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(parts.joined(separator: " ").prefix(3000)))
        guard let best = recognizer.dominantLanguage, best != .undetermined else { return nil }
        return best.rawValue
    }

    // MARK: Bediening op je AirPods, toetsenbord en vergrendelscherm

    private var targets: [(MPRemoteCommand, Any)] = []
    private func claimControls() {
        let c = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ run: @escaping @MainActor (ReaderVoice) -> Void) {
            command.isEnabled = true
            targets.append((command, command.addTarget { [weak self] _ in
                MainActor.assumeIsolated { guard let self, self.isActive else { return .noActionableNowPlayingItem }; run(self); return .success }
            }))
        }
        add(c.playCommand) { $0.resume() }; add(c.pauseCommand) { $0.pause() }; add(c.togglePlayPauseCommand) { $0.toggle() }
        add(c.nextTrackCommand) { $0.skip(1) }; add(c.previousTrackCommand) { $0.skip(-1) }
        #if os(iOS)
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            if began { MainActor.assumeIsolated { self?.pause() } }
        }, center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            // AirPods uit: niet ineens hardop door de luidspreker.
            let gone = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            if gone { MainActor.assumeIsolated { self?.pause() } }
        }]
        #endif
    }
    private func releaseControls() {
        guard system else { return }
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }
    private func publish() {
        MediaHub.shared.voiceChanged()
        guard system else { return }
        // Een privétab laat op het vergrendelscherm niet zien wat je leest.
        let shown = session?.isPrivate == true ? "JoeToep" : title
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: shown, MPMediaItemPropertyArtist: "Reader",
            MPNowPlayingInfoPropertyPlaybackRate: state == .speaking ? 1.0 : 0.0]
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = state == .speaking ? .playing : .paused
        #endif
    }
}
