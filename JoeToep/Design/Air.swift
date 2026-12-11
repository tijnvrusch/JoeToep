// V28 — Eén plek voor de ruimte in de interface. Alle maten van de zijbalk en de overlay worden met `scale`
// vermenigvuldigd (Instellingen › Look & spacing), zodat alles samen rustiger of compacter wordt.
import SwiftUI

enum Air {
    static let key = "interfaceSpacingV28"
    static let cardKey = "floatingPageV28"
    static let cardRadiusKey = "floatingPageRadiusV28"
    static let quietKey = "quietControlsV28"
    static let mediaButtonsKey = "mediaButtonsOnlyWithMediaV28"
    static let hintsKey = "overlayHintsV28"
    static let overlayWidthKey = "overlayWidthV28"
    static let range = 0.75...1.4
    static func clamp(_ v: Double) -> CGFloat { CGFloat(min(max(v, range.lowerBound), range.upperBound)) }
}

/// Achtergrond van de zijbalk én (bij een zwevende pagina) van de rand rond de pagina: één rustig vlak.
struct SidebarBackdrop: View {
    @ObservedObject var workspace: BrowserWorkspace
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @AppStorage(V26Prefs.Key.spaceTint) private var spaceTint = true
    @AppStorage(V26Prefs.Key.spaceTintStrength) private var strength = 0.14
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        ZStack {
            theme.background
            if spacesEnabled && spaceTint {
                let color = TabGroup.color(named: workspace.activeSpace.color), s = min(max(strength, 0), 0.5)
                LinearGradient(colors: [color.opacity(s), color.opacity(s * 0.35)], startPoint: .top, endPoint: .bottom)
                    .animation(Motion.fade(0.3), value: workspace.activeSpaceID)
            }
        }
        .allowsHitTesting(false)
    }
}
