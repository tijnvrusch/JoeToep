// V34.1 — iPhone: de laadstreep onder in de adrespil, zo vloeiend als die van Safari.
// De beweging komt uit LoadProgress en gaat vooruit berekend naar Core Animation. Die speelt hem buiten de app om af: de streep
// blijft vloeien als JoeToep het zelf even druk heeft, en de balk eromheen wordt nooit meer hertekend voor de voortgang.
#if os(iOS)
import SwiftUI
import UIKit
import Combine

struct FluidProgressBar: UIViewRepresentable {
    let session: WebSession
    let color: Color

    func makeUIView(context: Context) -> Strip { Strip() }
    func updateUIView(_ strip: Strip, context: Context) {
        strip.paint = UIColor(color).cgColor
        strip.follow(LoadTracker.of(session))
    }

    final class Strip: UIView {
        var paint: CGColor? { didSet { still { layer.sublayers?.forEach { $0.backgroundColor = paint } } } }
        private var tracker: LoadTracker?
        private var news: AnyCancellable?, wakeUp: AnyCancellable?
        /// Van welke lading de bovenste streep is. Een vorige dooft eronder in zijn eigen laag uit.
        private var shown: Double?

        /// Andere tab: de streep van die tab staat er meteen, op zijn eigen plek. Is die tab al klaar, dan is er niets te zien.
        func follow(_ next: LoadTracker) {
            guard next !== tracker else { return }
            tracker = next; shown = nil
            still { layer.sublayers?.forEach { $0.removeFromSuperlayer() } }
            news = next.news.sink { [weak self] in self?.play() }
            play()
        }
        /// Op de achtergrond of uit beeld gooit iOS lopende animaties weg: bij terugkomst opnieuw, op de plek waar hij dan hoort.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            wakeUp = window == nil ? nil : NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification).sink { [weak self] _ in self?.play() }
            if window != nil { play() }
        }
        /// De beweging is een deel van de breedte: bij draaien of een smallere pil verandert alleen de maat.
        override func layoutSubviews() { super.layoutSubviews(); still { layer.sublayers?.forEach(place) } }
        private func place(_ bar: CALayer) {
            let scale = max(1, traitCollection.displayScale), height = (2.5 * scale).rounded() / scale   // 8 beeldpunten, net als Safari
            bar.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: height)
            bar.position = CGPoint(x: 0, y: bounds.height - height / 2)
        }

        private func play() { if let run = tracker?.run, shown == run.start || !run.isEnding { still { play(run, from: CACurrentMediaTime()) } } }
        private func play(_ run: LoadProgress, from now: Double) {
            if shown != run.start {
                shown = run.start
                let new = CALayer()
                new.anchorPoint = CGPoint(x: 0, y: 0.5); new.backgroundColor = paint; new.allowsEdgeAntialiasing = true
                layer.addSublayer(new); place(new)
                if let all = layer.sublayers, all.count > 3 { all[0].removeFromSuperlayer() }
            }
            guard let bar = layer.sublayers?.last else { return }
            let quick = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            bar.removeAllAnimations()
            bar.opacity = run.isEnding ? 0 : 1
            bar.transform = CATransform3DMakeScale(run.isEnding ? 1 : run.value(at: now), 1, 1)
            if let over = run.over {
                guard over > now else { return }
                let ticks = LoadProgress.ticks(from: now, to: over)
                bar.add(film("transform.scale.x", ticks, quick, run.value), forKey: "place")
                bar.add(film("opacity", ticks, quick, run.opacity), forKey: "sight")
            } else {
                // Glijden vloeiend, daarna kruipen in een zuiniger tempo. Ze overlappen even; de laatste wint.
                let settled = max(now, run.settled), rest = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                bar.add(film("transform.scale.x", LoadProgress.ticks(from: now, to: settled + 0.1), quick, run.value), forKey: "place")
                bar.add(film("transform.scale.x", LoadProgress.creepTicks(from: settled), rest, run.value), forKey: "creep")
                if run.opacity(at: now) < 1 { bar.add(film("opacity", LoadProgress.ticks(from: now, to: now + LoadProgress.appear), quick, run.opacity), forKey: "sight") }
            }
        }
        private func film(_ key: String, _ ticks: [Double], _ rate: CAFrameRateRange, _ value: (Double) -> Double) -> CAAnimation {
            let film = CAKeyframeAnimation(keyPath: key), from = ticks[0], length = ticks[ticks.count - 1] - from
            film.values = ticks.map { value($0) as NSNumber }
            film.keyTimes = ticks.map { (($0 - from) / length) as NSNumber }
            film.beginTime = layer.convertTime(from, from: nil); film.duration = length
            film.fillMode = .forwards; film.isRemovedOnCompletion = false
            film.preferredFrameRateRange = rate
            return film
        }
        private func still(_ change: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit() }
    }
}

/// Volgt het laden van één tab, ook als die niet in beeld is of de zoekbalk openstaat. `isLoading` bepaalt begin en einde
/// (net als bij ✕/↻), WebKit's schatting alleen hoe ver de streep is.
@MainActor final class LoadTracker {
    private(set) var run: LoadProgress?
    let news = PassthroughSubject<Void, Never>()
    private var watching: Set<AnyCancellable> = []

    private static var key: UInt8 = 0
    /// Hoort bij de tab en verdwijnt met de tab.
    static func of(_ session: WebSession) -> LoadTracker {
        if let known = objc_getAssociatedObject(session, &key) as? LoadTracker { return known }
        let new = LoadTracker(session)
        objc_setAssociatedObject(session, &key, new, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return new
    }
    private init(_ session: WebSession) {
        let web = session.webView
        if session.isLoading { run = LoadProgress(joining: web.estimatedProgress, at: CACurrentMediaTime()) }
        session.$isLoading.removeDuplicates().dropFirst().sink { [weak self, weak web] in self?.turn($0, web?.estimatedProgress ?? 0) }.store(in: &watching)
        web.publisher(for: \.estimatedProgress, options: .new).sink { [weak self] in
            if self?.run?.report($0, at: CACurrentMediaTime()) == true { self?.news.send() }
        }.store(in: &watching)
    }
    private func turn(_ on: Bool, _ estimate: Double) {
        let now = CACurrentMediaTime()
        if !on { run?.end(at: now, rocket: !Motion.off && !UIAccessibility.isReduceMotionEnabled) }
        else if run?.goOn(at: now) != true { run = LoadProgress(at: now, estimate: estimate) }
        news.send()
    }
}
#endif
