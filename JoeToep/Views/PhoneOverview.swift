// V34.1 — iPhone: de overgang tussen pagina en tabbladoverzicht, zoals in Safari. De pagina zweeft als losse laag
// ("held") boven het raster: hij volgt je vinger, en vliegt bij loslaten met een veer naar zijn eigen kaart.
// De vlucht loopt in Core Animation en hapert dus niet als SwiftUI het raster opbouwt of van tab wisselt.
#if os(iOS)
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class PhoneOverview {
    static let shared = PhoneOverview()
    /// Het raster staat al klaar (onzichtbaar) terwijl je nog sleept.
    fileprivate(set) var prepared = false
    /// Deze kaart is leeg zolang zijn pagina nog onderweg is.
    fileprivate(set) var hiddenCard: UUID?
    @ObservationIgnored fileprivate weak var stage: PhoneOverviewStage?
    @ObservationIgnored fileprivate weak var page: UIView?
    @ObservationIgnored private let cards = NSHashTable<OverviewMarkerView>.weakObjects()
    /// Volgende keer sluiten zonder vlucht (bijv. "+": daar komt meteen de zoekbalk overheen).
    @ObservationIgnored var plainExit = false

    /// false = de gewone overgang van SwiftUI (iPad, Beweging verminderen, animaties uit).
    var animates: Bool { stage?.window != nil && page?.window != nil && !UIAccessibility.isReduceMotionEnabled && !Motion.off }

    fileprivate func register(_ marker: OverviewMarkerView) { if marker.card == nil { page = marker } else { cards.add(marker) } }
    fileprivate var hasCards: Bool { cards.allObjects.contains { $0.window != nil } }
    /// Kader van een kaart; bij dubbele kaarten (vastgezet, twee Spaces naast elkaar) de best zichtbare.
    fileprivate func frame(of id: UUID, in view: UIView) -> CGRect? {
        func seen(_ r: CGRect) -> CGFloat { let i = r.intersection(view.bounds); return i.isNull ? 0 : i.width * i.height }
        return cards.allObjects.filter { $0.card == id && $0.window != nil && $0.bounds.width > 20 }
            .map { $0.convert($0.bounds, to: view) }.max { seen($0) < seen($1) }.flatMap { seen($0) > 400 ? $0 : nil }
    }

    /// `showTabGrid` veranderde, langs welke weg dan ook (knop, kaart, Done, menu, sneltoets).
    func gridChanged(_ open: Bool, in workspace: BrowserWorkspace) {
        let plain = plainExit; plainExit = false
        guard animates, let stage, stage.workspace === workspace else { stage?.finish(); return }
        if open { stage.open() } else { stage.close(plain: plain) }
    }
    func begin() -> Bool { guard animates, let stage else { return false }; return stage.beginDrag() }
    func drag(up: CGFloat, dx: CGFloat) { stage?.drag(up: Double(up), dx: Double(dx)) }
    func abort() { stage?.abort() }
    func release(speed: CGFloat, side: CGFloat) -> Bool { stage?.release(speed: Double(speed), side: Double(side)) ?? false }
}

/// Onzichtbaar merkteken: zo is het kader van de pagina of een kaart op elk moment op te vragen, zonder schermverversing.
struct OverviewMarker: UIViewRepresentable {
    var card: UUID?
    func makeUIView(context: Context) -> OverviewMarkerView { let v = OverviewMarkerView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ view: OverviewMarkerView, context: Context) { view.card = card; PhoneOverview.shared.register(view) }
}
final class OverviewMarkerView: UIView { var card: UUID? }

/// Alleen dit stukje kaart kijkt of zijn pagina nog vliegt.
struct OverviewSlot: ViewModifier {
    let id: UUID
    func body(content: Content) -> some View {
        content.opacity(PhoneOverview.shared.hiddenCard == id ? 0 : 1).background { OverviewMarker(card: id) }
    }
}

/// Het raster: open, of onzichtbaar klaargezet tijdens het slepen.
struct TabGridLayer: View {
    @ObservedObject var workspace: BrowserWorkspace
    var body: some View {
        let open = workspace.showTabGrid
        ZStack {
            if open || PhoneOverview.shared.prepared {
                TabGrid(workspace: workspace).accessibilityAddTraits(open ? .isModal : [])
                    .opacity(open ? 1 : 0).allowsHitTesting(open).accessibilityHidden(!open)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(PhoneOverview.shared.animates ? nil : Motion.quick(0.22), value: open)
    }
}

struct PhoneOverviewLayer: UIViewRepresentable {
    let workspace: BrowserWorkspace
    let theme: JoeToepTheme
    func makeUIView(context: Context) -> PhoneOverviewStage { PhoneOverviewStage() }
    func updateUIView(_ stage: PhoneOverviewStage, context: Context) {
        stage.workspace = workspace; PhoneOverview.shared.stage = stage
        let d = UserDefaults.standard
        let tint = V26Prefs.spacesEnabled() && d.object(forKey: V26Prefs.Key.spaceTint) as? Bool ?? true
        let s = tint ? min(max(d.object(forKey: V26Prefs.Key.spaceTintStrength) as? Double ?? 0.14, 0), 0.5) : 0
        let color = TabGroup.color(named: workspace.activeSpace.color)
        stage.paint(UIColor(theme.background), top: UIColor(color.opacity(s)), bottom: UIColor(color.opacity(s * 0.35)))
    }
    static func dismantleUIView(_ stage: PhoneOverviewStage, coordinator: ()) { stage.finish() }
}

@MainActor
final class PhoneOverviewStage: UIView {
    private enum Phase { case idle, dragging, back, opening, closing }
    weak var workspace: BrowserWorkspace?
    private var phase = Phase.idle
    private let cover = UIView()        // alles onder de held: paginavlak meteen dicht, de rest in 0,1 s
    private let pageCover = UIView()
    private let backdrop = UIView()
    private let tint = CAGradientLayer()
    private var oldGrid: UIView?        // foto van het raster, vervaagt bij het sluiten
    private var hero: OverviewHero?
    private var link: CADisplayLink?
    private var serial = 0
    private var started = 0.0, revealed = false
    // Slepen
    private var up = 0.0, dx = 0.0, dx0 = 0.0, roundedAt: Double?
    private var residual = OverviewPose(), residualAt = 0.0
    private var hub: PhoneOverview { .shared }
    private var pace: Double { min(3, max(0.3, Motion.speed / 1.6)) }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false; isHidden = true; accessibilityElementsHidden = true
        backdrop.layer.addSublayer(tint)
        cover.addSubview(pageCover); cover.addSubview(backdrop); addSubview(cover)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func interrupted() { finish() }
    func paint(_ background: UIColor, top: UIColor, bottom: UIColor) {
        pageCover.backgroundColor = background; backdrop.backgroundColor = background; tint.colors = [top.cgColor, bottom.cgColor]
    }
    /// Draaien of een ander formaat: meteen naar de eindstand, nooit een laag op de verkeerde plek.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard cover.frame != bounds else { return }
        if phase != .idle { finish() }
        quietly { cover.frame = bounds; backdrop.frame = bounds; tint.frame = bounds }
    }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { finish() } }

    private func quietly(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }
    private var pagePose: OverviewPose? {
        guard let page = hub.page, page.window != nil, page.bounds.width > 40 else { return nil }
        return OverviewPose(page.convert(page.bounds, to: self))
    }
    private var now: Double { CACurrentMediaTime() }

    // MARK: Vinger

    func beginDrag() -> Bool {
        guard let workspace, !workspace.showTabGrid, let page = pagePose, phase != .dragging else { return false }
        serial += 1
        // V34.2: alleen te vangen als de hele pagina erop staat. Een nieuwe-tab-pagina vliegt terug als vervagende kaart; die begint opnieuw.
        let caught = hero.map { $0.isWhole && $0.id == workspace.selectedID && $0.page.distance(to: page) < 1 } ?? false, busy = phase != .idle
        if !caught { finish(); setHero(live(workspace.selected, page: page, fresh: busy)) }
        up = 0; dx = 0; residualAt = now
        residual = caught ? (hero?.pose ?? page) - page : OverviewPose()
        roundedAt = caught ? now - 1 : nil
        if caught { residual.radius -= 55; fade(backdrop, to: 1, 0.1) }   // V34.2: het vlak achter de pagina was al aan het weggaan
        phase = .dragging
        if !caught { quietly { cover.isHidden = false; cover.alpha = 1; backdrop.alpha = 0; pageCover.frame = page.rect; pageCover.alpha = 1 } }
        isHidden = false
        hero?.stop(); place(); startLink()
        DispatchQueue.main.async { [weak self] in if let self, self.phase == .dragging { self.hub.prepared = true } }   // eerst dit beeld
        return true
    }
    func drag(up: Double, dx: Double) {
        guard phase == .dragging else { return }
        if roundedAt == nil, up > OverviewMath.slack { roundedAt = now; dx0 = dx; fade(backdrop, to: 1, 0.1) }
        self.up = up; self.dx = roundedAt == nil ? 0 : dx - dx0
        place()
    }
    private func dragPose() -> OverviewPose? {
        guard let hero else { return nil }
        var p = OverviewMath.dragged(hero.page, up: up, dx: dx)
        p.radius *= min(1, max(0, roundedAt.map { (now - $0) / 0.06 } ?? 0))
        return p + residual * exp(-14 * (now - residualAt))
    }
    private func place() { if let p = dragPose() { hero?.set(p) } }
    /// Afgebroken door het systeem: altijd terug naar de pagina.
    func abort() { up = min(up, 40); _ = release(speed: 0, side: 0) }
    /// true = het overzicht gaat open.
    func release(speed: Double, side: Double) -> Bool {
        guard phase == .dragging, let hero, let workspace, let from = dragPose() else { return false }
        let velocity = OverviewMath.velocity(hero.page, up: up, speed: up > OverviewMath.slack ? speed : 0, side: up > OverviewMath.slack ? side : 0)
        guard OverviewMath.opens(up: up, speed: speed) else {
            phase = .back; stopLink()
            hero.fly(OverviewFlight(from: from, to: hero.page, velocity: velocity, spring: OverviewSpring.back.paced(Motion.speed), staysRound: true))
            fade(backdrop, to: 0, 0.15, delay: 0.05)
            end(after: hero.duration) { [weak self] in self?.finish() }
            return false
        }
        var start = from; start.radius = max(from.radius, 40 * from.width / hero.page.width)   // heel snelle veeg: hoeken toch meteen rond
        land(from: start, velocity: velocity, spring: .release)
        workspace.showTabGrid = true   // komt via gridChanged terug in open(), die ziet dat hij al vliegt
        return true
    }

    // MARK: Pagina → kaart

    func open() {
        guard phase != .opening, let workspace else { return }
        let caught = phase != .idle && hero?.id == workspace.selectedID && hero?.isWhole == true
        if !caught {
            finish()
            guard let page = pagePose else { return }
            setHero(live(workspace.selected, page: page))
            quietly { cover.isHidden = false; cover.alpha = 1; backdrop.alpha = 0; pageCover.frame = page.rect; pageCover.alpha = 1 }
        }
        guard let hero else { return }
        isHidden = false
        fade(backdrop, to: 1, 0.1)
        var from = hero.pose; if !caught { from.radius = 30 }
        land(from: from, velocity: hero.velocity, spring: .open)
    }
    private func land(from: OverviewPose, velocity: OverviewPose, spring: OverviewSpring) {
        guard let hero, let workspace else { return }
        serial += 1; phase = .opening; started = now; revealed = false
        hub.hiddenCard = hero.id
        hero.fly(OverviewFlight(from: from, to: target(hero.id) ?? guess(workspace), velocity: velocity, spring: spring.paced(Motion.speed)))
        startLink(); CATransaction.flush()
    }
    private func target(_ id: UUID) -> OverviewPose? {
        hub.frame(of: id, in: self).map { var p = OverviewPose($0); p.radius = 18; return p }
    }
    /// Raster nog niet opgebouwd: alvast die kant op; zodra de kaart er is buigt de vlucht bij, met dezelfde vaart.
    private func guess(_ workspace: BrowserWorkspace) -> OverviewPose {
        let i = workspace.visibleTabs.firstIndex { $0.id == workspace.selectedID } ?? 0
        let columns = max(1, Int((bounds.width - 20) / 166)), w = (Double(bounds.width) - 36 - 16 * Double(columns - 1)) / Double(columns)
        return OverviewPose(x: 18 + w / 2 + Double(i % columns) * (w + 16), y: Double(bounds.midY), width: w, height: w / 0.82, radius: 18)
    }
    private func landed() {
        serial += 1; phase = .idle; stopLink()
        let old = hero; hero = nil
        hub.hiddenCard = nil; hub.prepared = false
        fade(cover, to: 0, 0.1)
        guard let old else { finish(); return }
        let mine = serial
        // De echte kaart staat eronder al klaar; kort overvloeien vangt elk klein verschil op.
        // Pas vervagen als SwiftUI de kaart heeft kunnen tekenen; is de app druk, dan blijft de pagina zolang staan (geen gat).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.serial == mine else { return }
            self.fade(old, to: 0, 0.14)
            self.end(after: 0.18) { [weak self] in self?.finish() }
        }
    }

    // MARK: Kaart → pagina

    func close(plain: Bool) {
        guard let workspace, let page = pagePose, let window else { finish(); return }
        let tab = workspace.selected
        let picture = window.snapshotView(afterScreenUpdates: false)
        let card = plain ? nil : target(tab.id)
        let running = !plain && phase == .opening && hero?.id == tab.id ? hero : nil
        let pose = running?.pose, velocity = running?.velocity
        var face: UIView?
        if running == nil, let card { face = window.resizableSnapshotView(from: convert(CGRect(x: card.rect.minX, y: card.rect.minY, width: card.width, height: card.height - 18), to: window), afterScreenUpdates: false, withCapInsets: .zero) }
        if running == nil { finish() }
        serial += 1
        hub.hiddenCard = nil; hub.prepared = false; stopLink()
        oldGrid?.removeFromSuperview()
        quietly {
            isHidden = false; cover.isHidden = false; cover.layer.removeAllAnimations(); cover.alpha = 1
            backdrop.layer.removeAllAnimations(); backdrop.alpha = 1
            pageCover.frame = page.rect; pageCover.alpha = card == nil && running == nil ? 0 : 1
            if let picture { picture.frame = convert(window.bounds, from: window); insertSubview(picture, aboveSubview: cover); oldGrid = picture }
        }
        if let picture { fade(picture, to: 0, 0.17); shrink(picture) }
        fade(backdrop, to: 0, 0.17, delay: picture == nil ? 0 : 0.08)
        guard let start = pose ?? card else {   // nieuwe tab of kaart buiten beeld: gewoon overvloeien
            phase = .closing; CATransaction.flush(); end(after: 0.28 / pace) { [weak self] in self?.finish() }; return
        }
        let flying = running ?? OverviewHero(id: tab.id, page: page, background: pageCover.backgroundColor, live: Self.isLive(tab, workspace) ? tab.session.webView : nil, picture: nil, face: face, card: card)
        if running == nil { flying.set(start); setHero(flying) }
        phase = .closing
        flying.fly(OverviewFlight(from: start, to: page, velocity: velocity ?? OverviewPose(), spring: OverviewSpring.close.paced(Motion.speed), staysRound: true))
        if let face { fade(face, to: 0, 0.16, delay: 0.04) }
        // Nieuwe-tab-pagina en andere schermen zonder live beeld: halverwege overvloeien in de echte pagina.
        let live = flying.isLive
        if !live { fade(flying, to: 0, 0.16, delay: 0.16); fade(pageCover, to: 0, 0.02, delay: 0.14) }
        CATransaction.flush()
        end(after: flying.duration) { [weak self] in
            guard let self else { return }   // end() bewaakt zelf al of er intussen iets nieuws begon
            // Intussen een andere tab (link van buiten)? Dan zacht in plaats van in één keer.
            if live, workspace.selectedID != flying.id { self.pageCover.alpha = 0; self.fade(flying, to: 0, 0.15); self.end(after: 0.15) { self.finish() } } else { self.finish() }
        }
    }

    // MARK: Hulp

    private static func isLive(_ tab: BrowserTab, _ workspace: BrowserWorkspace) -> Bool {
        let s = tab.session
        return !s.showsNewTabPage && !s.coversBlankPage && s.problem == nil && !s.isFloating && workspace.split == nil && s.hasPage && s.webView.window != nil
    }
    /// `fresh`: er vloog nog iets over het scherm; dan eerst opnieuw tekenen, anders staat dat op de foto.
    private func live(_ tab: BrowserTab, page: OverviewPose, fresh: Bool = false) -> OverviewHero {
        let live = workspace.map { Self.isLive(tab, $0) } ?? false
        // Altijd ook een foto eronder: valt het live beeld even weg, dan zie je nooit een leeg vlak.
        let picture = window.flatMap { w in w.resizableSnapshotView(from: convert(page.rect, to: w), afterScreenUpdates: fresh, withCapInsets: .zero) }
        return OverviewHero(id: tab.id, page: page, background: pageCover.backgroundColor, live: live ? tab.session.webView : nil, picture: picture)
    }
    private func setHero(_ new: OverviewHero) { hero?.removeFromSuperview(); hero = new; quietly { addSubview(new) } }
    private func fade(_ view: UIView, to alpha: CGFloat, _ duration: Double, delay: Double = 0) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = view.layer.presentation()?.opacity ?? view.layer.opacity; a.toValue = alpha
        a.duration = duration / pace; a.beginTime = now + delay / pace; a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        quietly { view.layer.opacity = Float(alpha); view.layer.add(a, forKey: "fade") }
    }
    private func shrink(_ view: UIView) {
        let a = CABasicAnimation(keyPath: "transform.scale"); a.fromValue = 1; a.toValue = 0.95; a.duration = 0.2 / pace
        a.timingFunction = CAMediaTimingFunction(name: .easeOut); view.layer.add(a, forKey: "shrink")
    }
    private func end(after delay: Double, _ body: @escaping () -> Void) {
        serial += 1; let mine = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in if self?.serial == mine { body() } }
    }
    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l
    }
    private func stopLink() { link?.invalidate(); link = nil }
    @objc private func tick() {
        guard let hero else { stopLink(); return }
        switch phase {
        case .dragging: place()
        case .opening:
            let t = now - started
            if !revealed, hub.hasCards || t > 0.4 { revealed = true; fade(cover, to: 0, 0.22) }   // raster vloeit in
            if t < 1.2, let to = target(hero.id), let flight = hero.flight, to.distance(to: flight.to) > 0.5 {   // kaart gevonden, of er wordt gescrold
                hero.fly(OverviewFlight(from: hero.pose, to: to, velocity: hero.velocity, spring: flight.spring))
            }
            if revealed, hero.arrived || hero.settled || t > 1 { landed() }
        default: stopLink()
        }
    }
    /// Alles opruimen: wat er ook gebeurde, hierna staat er geen losse laag meer.
    func finish() {
        serial += 1; phase = .idle; stopLink()
        quietly {
            for v in subviews where v !== cover { v.removeFromSuperview() }
            hero = nil; oldGrid = nil
            cover.layer.removeAllAnimations(); backdrop.layer.removeAllAnimations(); pageCover.layer.removeAllAnimations()
            cover.isHidden = true; isHidden = true
        }
        if hub.hiddenCard != nil { hub.hiddenCard = nil }
        if hub.prepared { hub.prepared = false }
    }
}

/// De zwevende pagina: afgerond kader met daarin de pagina, bovenkant uitgelijnd.
@MainActor
private final class OverviewHero: UIView {
    let id: UUID, page: OverviewPose, isLive: Bool, isWhole: Bool   // isWhole: de hele pagina staat erop (levend of als foto)
    private let content = UIView()
    private(set) var flight: OverviewFlight?
    private var takeoff = 0.0, rest: OverviewPose
    private(set) var duration = 0.0

    init(id: UUID, page: OverviewPose, background: UIColor?, live: UIView?, picture: UIView?, face: UIView? = nil, card: OverviewPose? = nil) {
        self.id = id; self.page = page; rest = page
        let size = CGSize(width: page.width, height: page.height)
        let mirror = live.flatMap(Self.portal)
        isLive = mirror != nil; isWhole = mirror != nil || picture != nil
        super.init(frame: page.rect)
        backgroundColor = background; clipsToBounds = true; layer.cornerCurve = .continuous
        layer.borderWidth = 0.5; layer.borderColor = UIColor(white: 0.5, alpha: 0.25).cgColor
        content.layer.anchorPoint = CGPoint(x: 0.5, y: 0); content.bounds = CGRect(origin: .zero, size: size)
        if let picture { picture.frame = content.bounds; content.addSubview(picture) }
        if let mirror, let live { mirror.frame = CGRect(x: (size.width - live.bounds.width) / 2, y: 0, width: live.bounds.width, height: live.bounds.height); content.addSubview(mirror) }
        if let face, let card {   // de kaart zelf, vervaagt zodra hij opstijgt
            let k = 1 / OverviewMath.fill(card, page: page)
            face.frame = CGRect(x: (page.width - card.width * k) / 2, y: 0, width: card.width * k, height: (card.height - 18) * k); content.addSubview(face)
        }
        addSubview(content); set(page)
    }
    required init?(coder: NSCoder) { nil }

    /// Levende spiegel van de webweergave (video speelt gewoon door). Bestaat hij niet, dan blijft de foto staan.
    private static func portal(_ source: UIView) -> UIView? {
        guard let type = NSClassFromString("_UIPortalView") as? UIView.Type else { return nil }
        let view = type.init(frame: source.bounds)
        guard view.responds(to: NSSelectorFromString("setSourceView:")) else { return nil }
        view.setValue(source, forKey: "sourceView")
        for (key, value) in [("matchesAlpha", false), ("matchesTransform", false), ("matchesPosition", false), ("hidesSourceView", false)]
        where view.responds(to: NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")) { view.setValue(value, forKey: key) }
        view.isUserInteractionEnabled = false
        return view
    }

    private var elapsed: Double { CACurrentMediaTime() - takeoff }
    var pose: OverviewPose { flight?.pose(at: elapsed) ?? rest }
    var velocity: OverviewPose { flight?.velocity(at: elapsed) ?? OverviewPose() }
    /// Op zijn plek en zo goed als stil: de echte kaart (met ✕ en rand) mag het overnemen.
    var settled: Bool { flight.map { pose.distance(to: $0.to) < 1.5 && velocity.distance(to: OverviewPose()) < 25 } ?? true }
    var arrived: Bool { flight == nil || elapsed >= duration }

    func set(_ p: OverviewPose) {
        rest = p
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: p.x, y: p.y); layer.bounds = CGRect(x: 0, y: 0, width: max(1, p.width), height: max(1, p.height))
        layer.cornerRadius = max(0, p.radius)
        content.layer.position = CGPoint(x: p.width / 2, y: 0)
        let s = OverviewMath.fill(p, page: page); content.layer.transform = CATransform3DMakeScale(s, s, 1)
        CATransaction.commit()
    }
    func stop() { rest = pose; flight = nil; layer.removeAnimation(forKey: "vlucht"); content.layer.removeAnimation(forKey: "vlucht"); set(rest) }

    /// Alle eigenschappen uit dezelfde veer, 120 stappen per seconde, uitgevoerd door de render-server.
    func fly(_ f: OverviewFlight) {
        duration = f.duration; takeoff = CACurrentMediaTime(); flight = f
        let n = max(2, Int(duration * 120))
        var poses = (0...n).map { f.pose(at: Double($0) * duration / Double(n)) }; poses[n] = f.to
        func track(_ key: String, _ value: (OverviewPose) -> Any) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: key); a.values = poses.map(value); a.calculationMode = .linear; a.duration = duration; return a
        }
        func add(_ tracks: [CAKeyframeAnimation], to layer: CALayer) {
            let g = CAAnimationGroup(); g.animations = tracks; g.duration = duration
            if #available(iOS 15, *) { g.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120) }
            layer.add(g, forKey: "vlucht")
        }
        set(f.to)
        add([track("position") { CGPoint(x: $0.x, y: $0.y) }, track("bounds") { CGRect(x: 0, y: 0, width: max(1, $0.width), height: max(1, $0.height)) },
             track("cornerRadius") { max(0, $0.radius) }], to: layer)
        add([track("position") { CGPoint(x: $0.width / 2, y: 0) }, track("transform.scale") { [page] in OverviewMath.fill($0, page: page) }], to: content.layer)
    }
}

private extension OverviewPose {
    init(_ r: CGRect) { self.init(x: Double(r.midX), y: Double(r.midY), width: Double(r.width), height: Double(r.height)) }
    var rect: CGRect { CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height) }
}
#endif
