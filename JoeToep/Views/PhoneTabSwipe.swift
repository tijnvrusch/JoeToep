// V30.1 — iPhone: tabs wisselen zoals in Safari. Veeg je over de adresbalk opzij, dan schuift de hele
// pagina met je vinger mee en komt de buurtab (als voorbeeldplaatje) ernaast binnen. Loslaten voorbij de
// helft of met vaart = wisselen, met een veer die je vaart overneemt; anders veert de pagina terug.
// Omhoog vegen laat de pagina krimpen en opent het taboverzicht.
#if os(iOS)
import SwiftUI
import UIKit
import Observation

@MainActor @Observable
final class PhoneTabSwipe {
    static let shared = PhoneTabSwipe()
    /// Horizontale verschuiving van de pagina (pt).
    var dx: CGFloat = 0
    /// Verticale beweging omhoog (≤ 0).
    var dy: CGFloat = 0
    @ObservationIgnored var width: CGFloat = 390
    @ObservationIgnored var generation = 0

    /// Hoeveel de pagina krimpt bij omhoog vegen (0…1).
    var lift: CGFloat { min(1, max(0, -dy / 260)) }

    func track(dx: CGFloat, dy: CGFloat, canSwitch: Bool) {
        if abs(dx) > abs(dy) {
            // Eén tab: met weerstand (zoals Safari aan het eind van de rij).
            self.dx = canSwitch ? dx : CGFloat(SpaceSwipe.rubber(Double(dx), limit: 40))
            self.dy = 0
        } else if dy < 0 {
            self.dy = dy; self.dx = 0
        }
    }

    /// Wissel naar de buurtab (`step` = +1 volgende, -1 vorige): pagina schuift helemaal uit beeld, daarna
    /// zonder animatie wisselen en de verschuiving terugzetten (de nieuwe tab staat dan precies waar het plaatje stond).
    func commit(step: Int, velocity: CGFloat, switchTab: @escaping () -> Void) {
        generation &+= 1
        let gen = generation
        let target = step > 0 ? -width : width
        let remaining = Double(target - dx)
        let spring = Motion.swipe(velocity: abs(remaining) < 1 ? 0 : min(30, max(0, Double(velocity) / remaining)))
        withAnimation(spring) { dx = target } completion: {
            guard gen == self.generation else { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { switchTab(); self.dx = 0 }
        }
    }

    func cancel(velocity: CGFloat = 0) {
        generation &+= 1
        let remaining = Double(-dx)
        withAnimation(Motion.swipe(velocity: abs(remaining) < 1 ? 0 : min(30, max(0, Double(velocity) / remaining)))) { dx = 0; dy = 0 }
    }
}

/// Schuift/krimpt de pagina en toont de buurtab ernaast.
struct PhoneSwipeEffect: ViewModifier {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject private var previews = TabPreviewStore.shared
    @Environment(\.joeToepTheme) private var theme
    private var swipe: PhoneTabSwipe { PhoneTabSwipe.shared }

    private func neighbour(_ step: Int) -> BrowserTab? {
        let tabs = workspace.visibleTabs
        guard tabs.count > 1, let i = tabs.firstIndex(where: { $0.id == workspace.selectedID }) else { return nil }
        return tabs[(i + step + tabs.count) % tabs.count]
    }

    func body(content: Content) -> some View {
        let dx = swipe.dx, lift = swipe.lift
        content
            .offset(x: dx)
            .scaleEffect(1 - lift * 0.14, anchor: .center)
            .clipShape(RoundedRectangle(cornerRadius: lift > 0 ? 18 + lift * 14 : (dx != 0 ? 18 : 0), style: .continuous))
            .shadow(color: .black.opacity(dx != 0 || lift > 0 ? 0.25 : 0), radius: 18)
            .background {
                GeometryReader { g in
                    ZStack {
                        theme.background
                        if dx < 0, let next = neighbour(1) { page(next, size: g.size).offset(x: g.size.width + dx + 12) }
                        if dx > 0, let previous = neighbour(-1) { page(previous, size: g.size).offset(x: -g.size.width + dx - 12) }
                    }
                    .onAppear { swipe.width = g.size.width + 12 }
                    .onChange(of: g.size.width) { _, w in swipe.width = w + 12 }
                }
                .ignoresSafeArea()
            }
    }

    @ViewBuilder private func page(_ tab: BrowserTab, size: CGSize) -> some View {
        ZStack(alignment: .top) {
            theme.background
            if let image = previews.images[tab.id] {
                Image(uiImage: image).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height, alignment: .top).clipped()
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "globe").font(.system(size: 34, weight: .light)).foregroundStyle(theme.secondary)
                    Text(tab.title.isEmpty ? "New Tab" : tab.title).font(.callout).foregroundStyle(theme.secondary).lineLimit(2)
                }
                .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Alleen met de iPhone-balk actief.
struct PhoneSwipeEffectIf: ViewModifier {
    let enabled: Bool
    @ObservedObject var workspace: BrowserWorkspace
    func body(content: Content) -> some View {
        if enabled { content.modifier(PhoneSwipeEffect(workspace: workspace)) } else { content }
    }
}
#endif
