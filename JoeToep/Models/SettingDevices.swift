import Foundation

/// V34.4 — Welke instelling hoort bij welk apparaat. De pagina's én de zoekfunctie in de instellingen gebruiken dit, zodat je nooit
/// een schakelaar ziet (of vindt) die op dit apparaat niets doet. `Scripts/check_settings_search.py` vergelijkt de lijsten met de schermen.
enum SettingDevices {
    static let onlyMac: Set<String> = [
        "Automatic floating video fallback", "Bring JoeToep forward when native PiP ends", "Fullscreen player", "Fullscreen speed", "Shift-click a link to peek",
        "Show when the pointer reaches the top edge", "Smart PiP with multiple displays", "Swipe the sidebar to switch Spaces"
    ]
    /// iPhone en iPad.
    static let onlyTouch: Set<String> = [
        "Apple streaming engine (360p, video AirPlay, inline auto-PiP)", "Return to portrait after fullscreen", "Rotate fullscreen to landscape", "Show AirPlay button", "Show JoeToep / #yolo",
        "Use Apple player (off = Safe Fullscreen)"
    ]
    static let onlyPhone: Set<String> = [
        "Auto-rotate fullscreen (even with rotation lock)", "Fullscreen when rotating to landscape", "Instant rotation (keep the page in portrait)", "Leave fullscreen when rotating back to portrait",
        "Mini player above the bar", "One simple bar", "YouTube fullscreen instead of Apple player"
    ]
    /// Op de iPhone is er geen zijbalk, geen tabbalk, geen plek voor twee pagina's en meestal geen toetsenbord.
    static let notPhone: Set<String> = [
        "Vertical sidebar (like Arc)", "One bar: tabs and buttons together", "Quiet sidebar", "Media buttons only on pages with media", "Overlay width", "Keyboard hints", "Ctrl-Tab overview", "Preview size", "Tabs shown",
        "Space switcher in the sidebar", "Space name in the tab bar", "Keyboard shortcuts for Spaces (⌃1…⌃9)",
        "Show YouTube controls for arrow keys",
        "Split View", "Stack panes vertically by default", "Title bar above each pane", "Highlight the focused pane"
    ]
    /// Uitleg die op de iPhone anders luidt, omdat daar geen toetsen en geen zijbalk zijn.
    static let phoneTexts = [
        "Show Settings button": "Gear button for these settings.",
        "Peek": "Opens a link in a floating preview above the page; close it, or keep it as a tab.",
        "Page assistant": "Summarises the page, lists key points or answers questions about it, on this device.",
        "Interface spacing": "One slider for the room between elements in the search bar.",
        "Floating page": "Gives the page round corners above the bar. Off: edge to edge.",
        "Liquid Glass (tabs and panels)": "Glass effect for tabs and panels.",
        "Tint with the Space colour": "The tab overview takes on a soft tint of the active Space's colour.",
        "Search bar": "Floating search bar; type a platform name to search there."
    ]
    static func isOffered(_ title: String, on device: ActionContext.Device) -> Bool {
        switch device {
        case .mac: !onlyTouch.contains(title) && !onlyPhone.contains(title)
        case .pad: !onlyMac.contains(title) && !onlyPhone.contains(title)
        case .phone: !onlyMac.contains(title) && !notPhone.contains(title)
        }
    }
}
