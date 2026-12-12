// V29.3 — Spaces als pagina's naast elkaar, zoals in Arc: tijdens het vegen schuift de buur-Space er live
// naast mee (1-op-1 met je vingers), en na het loslaten loopt een veer door met precies jouw vaart.
// Gebruikt door de zijbalk (Mac, iPad) en het tabbladoverzicht (iPhone, iPad).
//
// Snelheid: alleen deze kleine view leest de veegstand (via Observation), dus de rest van de zijbalk of het
// overzicht wordt tijdens het vegen niet elke frame opnieuw opgebouwd — dat houdt het op 120 Hz.
import Observation
import SwiftUI

@MainActor @Observable
final class SpacePagerModel {
    /// Hoe ver de pagina's nu verschoven zijn (punten).
    private(set) var offset: CGFloat = 0
    /// Waar de buur-Space nu ligt: +1 rechts (volgende), −1 links (vorige), 0 = alleen de actieve Space.
    private(set) var side = 0
    /// Breedte van één pagina (wordt door de view bijgehouden).
    @ObservationIgnored var width: CGFloat = 250
    /// iPhone: een kaart claimt de veeg (sluiten) → dan niet van Space wisselen.
    @ObservationIgnored var cardSwiping = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var swipe = SpaceSwipe()
    /// Er loopt nu een veeg (tussen begin en loslaten).
    @ObservationIgnored private(set) var tracking = false

    var isMoving: Bool { side != 0 }

    /// Begin van een nieuw gebaar.
    func begin() {
        swipe = SpaceSwipe(); swipe.pageWidth = Double(width); swipe.threshold = SpaceSwipe.pageThreshold(Double(width))
        generation += 1; tracking = true
    }
    /// Totale verschuiving van je vingers sinds het begin (voor DragGesture).
    func drag(dx: CGFloat, dy: CGFloat) {
        let x0 = swipe.x, y0 = swipe.y
        swipe.track(dx: Double(dx) - x0, dy: Double(dy) - y0)
        apply()
    }
    /// Losse stapjes (voor de trackpad op de Mac).
    func add(dx: CGFloat, dy: CGFloat) { swipe.track(dx: Double(dx), dy: Double(dy)); apply() }
    private func apply() {
        // Alleen bij echte verandering schrijven: verticaal scrollen raakt de pager dan niet.
        let x = CGFloat(swipe.offset)
        if x != 0, side != (x < 0 ? 1 : -1) { side = x < 0 ? 1 : -1 }
        if offset != x { offset = x }
    }
    var passedThreshold: Bool { swipe.passedThreshold }
    var isHorizontal: Bool { swipe.isHorizontal }

    /// Loslaten. `velocity` in punten per seconde; `switchTo` wisselt de Space (+1/−1).
    /// Geeft de gekozen stap terug (0 = terugveren).
    @discardableResult
    func end(velocity: CGFloat, switchTo: (Int) -> Void) -> Int {
        let step = swipe.isHorizontal ? swipe.finish(velocityX: Double(velocity)) : 0
        settle(step: step, velocity: velocity, switchTo: switchTo)
        swipe = SpaceSwipe(); tracking = false
        return step
    }
    /// Gebaar afgebroken: terug naar rust.
    func cancel() { settle(step: 0, velocity: 0, switchTo: { _ in }); swipe = SpaceSwipe(); tracking = false }

    private func settle(step: Int, velocity: CGFloat, switchTo: (Int) -> Void) {
        guard step != 0 || offset != 0 || side != 0 else { return }   // niets verschoven (bijv. gewoon gescrold)
        generation += 1
        let mine = generation
        // Na het wisselen ligt de nieuwe Space op plek 0; de oude aan de andere kant. Elke pagina loopt zo
        // van waar hij nu staat naar zijn eindplek, dus er verspringt niets.
        let remaining = step == 0 ? offset : offset + CGFloat(step) * width
        let animation = Motion.swipe(velocity: SpaceSwipe.springVelocity(Double(velocity), remaining: Double(remaining)))
        withAnimation(animation) {
            if step != 0 { switchTo(step); side = -step }
            offset = 0
        } completion: { [weak self] in
            guard let self, self.generation == mine else { return }   // er is al een nieuw gebaar bezig
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) { self.side = 0 }   // de buur ligt dan buiten beeld: zonder animatie weghalen
        }
        if animation == nil { side = 0 }
    }
}

/// Toont de actieve Space en (tijdens het vegen) de buur-Space ernaast.
struct SpacePager<Page: View>: View {
    @ObservedObject var workspace: BrowserWorkspace
    let model: SpacePagerModel
    /// Iets minder schuiven dan de breedte (bijv. de titel boven het overzicht); 1 = hele pagina's.
    var parallax: CGFloat = 1
    /// Hoe sterk een pagina wegvaagt naar de rand (1 = helemaal weg op de plek van de buur).
    var fade: Double = 0.7
    var maxFade: Double = 0.55
    @ViewBuilder let page: (UUID) -> Page

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ForEach(ids, id: \.self) { id in
                    let slot: CGFloat = id == workspace.activeSpaceID ? 0 : CGFloat(model.side)
                    let x = (slot * w + model.offset) * parallax
                    page(id)
                        .frame(width: w, height: geo.size.height, alignment: .topLeading)
                        .offset(x: x)
                        // Licht wegvagen naar de rand, zoals Arc (alleen ondoorzichtigheid: goedkoop voor de GPU).
                        .opacity(1 - min(maxFade, Double(abs(x) / max(1, w * parallax)) * fade))
                        .zIndex(slot == 0 ? 1 : 0)
                        .allowsHitTesting(slot == 0)
                        // Wisselen via een knop of sneltoets (geen veeg): de nieuwe Space schuift in vanaf zijn kant.
                        .transition(.asymmetric(insertion: .move(edge: workspace.spaceDirection > 0 ? .trailing : .leading).combined(with: .opacity),
                                                removal: .move(edge: workspace.spaceDirection > 0 ? .leading : .trailing).combined(with: .opacity)))
                }
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            .onAppear { if parallax == 1 { model.width = max(1, w) } }
            .onChange(of: w) { _, new in if parallax == 1 { model.width = max(1, new) } }
        }
        .clipped()
    }

    private var ids: [UUID] {
        let active = workspace.activeSpaceID
        guard model.side != 0, workspace.spaces.count > 1,
              let other = SpaceLogic.neighbour(of: active, in: workspace.spaces, offset: model.side), other != active else { return [active] }
        return [active, other]
    }
}
