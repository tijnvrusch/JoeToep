import Foundation

/// V34.4 — Welke instelling hoort bij welk apparaat. De pagina's én de zoekfunctie in de instellingen gebruiken dit, zodat je nooit
/// een schakelaar ziet (of vindt) die op dit apparaat niets doet. `Scripts/check_settings_search.py` vergelijkt de lijsten met de schermen.
enum SettingDevices {
    static let onlyMac: Set<String> = [
        "Automatic floating video fallback", "Bring JoeToep forward when native PiP ends", "Fullscreen player", "Fullscreen speed", "Shift-click a link to peek",
        "Show when the pointer reaches the top edge", "Smart PiP with multiple displays", "Swipe the sidebar to switch Spaces"
    ]
    static let onlyTouch: Set<String> = [
        "Apple streaming engine (360p, video AirPlay, inline auto-PiP)", "Auto-rotate fullscreen (even with rotation lock)", "Fullscreen when rotating to landscape", "Instant rotation (keep the page in portrait)",
        "Leave fullscreen when rotating back to portrait", "Return to portrait after fullscreen", "Rotate fullscreen to landscape", "Show AirPlay button", "Show JoeToep / #yolo",
        "Use Apple player (off = Safe Fullscreen)", "YouTube fullscreen instead of Apple player"
    ]
    static let onlyPhone: Set<String> = ["Mini player above the bar", "One simple bar"]
    /// Op de iPhone is er geen zijbalk, geen tabbalk, geen plek voor twee pagina's en meestal geen toetsenbord.
    static let notPhone: Set<String> = [
        "Vertical sidebar (like Arc)", "One bar: tabs and buttons together", "Quiet sidebar", "Media buttons only on pages with media", "Overlay width", "Keyboard hints", "Ctrl-Tab overview", "Preview size", "Tabs shown",
        "Space switcher in the sidebar", "Space name in the tab bar", "Keyboard shortcuts for Spaces (⌃1…⌃9)",
        "Split View", "Stack panes vertically by default", "Title bar above each pane", "Highlight the focused pane"
    ]
    static func isOffered(_ title: String, on device: ActionContext.Device) -> Bool {
        switch device {
        case .mac: !onlyTouch.contains(title) && !onlyPhone.contains(title)
        case .pad: !onlyMac.contains(title) && !onlyPhone.contains(title)
        case .phone: !onlyMac.contains(title) && !notPhone.contains(title)
        }
    }
}
