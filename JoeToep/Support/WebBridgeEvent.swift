import Foundation

struct WebBridgeEvent {
    enum Name: String { case ready, automaticFullscreen, state, pipFailure, windowFullscreen, enterWindowFullscreen, exitWindowFullscreen, sponsorSkipped, instantFullscreen, finished }
    let name: Name
    let documentID: String
    let videoID: Int
    let playing: Bool
    let buffering: Bool
    let muted: Bool   // V31.1
    let fullscreen: Bool
    let stage: Bool
    let pip: Bool
    let width: Int
    let height: Int
    let token: Int
    let message: String
    let seconds: Double
    /// V34.3.1: de snelheid van de video in de pagina; nil als er geen video is of de waarde nergens op slaat.
    let rate: Double?
    init?(body: Any) {
        guard let d = body as? [String: Any], let raw = d["event"] as? String,
              let name = Name(rawValue: raw), let documentID = d["documentID"] as? String,
              !documentID.isEmpty, documentID.count <= 80 else { return nil }
        self.name = name; self.documentID = documentID
        videoID = (d["videoID"] as? Int) ?? 0
        playing = (d["playing"] as? Bool) ?? false
        buffering = (d["buffering"] as? Bool) ?? false
        muted = (d["muted"] as? Bool) ?? false
        fullscreen = (d["fullscreen"] as? Bool) ?? false
        stage = (d["stage"] as? Bool) ?? false
        pip = (d["pip"] as? Bool) ?? false
        width = min(max((d["width"] as? Int) ?? 0, 0), 16384)
        height = min(max((d["height"] as? Int) ?? 0, 0), 16384)
        token = (d["token"] as? Int) ?? 0
        message = String(((d["message"] as? String) ?? "Unavailable").prefix(180))
        let rawSeconds = (d["seconds"] as? Double) ?? 0
        seconds = rawSeconds.isFinite ? min(max(rawSeconds, 0), 36_000) : 0
        rate = (d["rate"] as? Double).flatMap { (0.1...4).contains($0) ? $0 : nil }
    }
}

/// V34.2: een tijd die uit een webpagina komt. Een livestream duurt oneindig en een rare pagina kan elk getal geven;
/// `Int(...)` van zo'n getal laat de app crashen. Een bewaarde positie zou dat zelfs bij elke start opnieuw doen.
enum PageNumber {
    static func seconds(_ value: Any?) -> Double {
        guard let time = value as? Double, time.isFinite else { return 0 }
        return min(max(time, 0), 1_000_000_000)   // past ook in de kleine Int van de Apple Watch
    }
}
