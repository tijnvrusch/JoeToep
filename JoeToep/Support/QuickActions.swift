// V34 — app-icoon vasthouden: zoeken, privétab, laatst gesloten tab, of verder met wat er speelde.
#if os(iOS)
import UIKit

enum QuickAction: String {
    case search, privateTab, reopen, library

    /// De app kan net starten: even wachten tot er een venster is.
    @MainActor static func perform(_ type: String, attempt: Int = 0) {
        guard let action = QuickAction(rawValue: type.components(separatedBy: ".").last ?? "") else { return }
        guard let ws = BrowserWorkspace.active else {
            if attempt < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { perform(type, attempt: attempt + 1) } }
            return
        }
        ws.showTabGrid = false; ws.showCommandBar = false; ws.panel = nil
        switch action {
        case .search: ws.requestNewTab()
        case .privateTab: ws.addPrivateTab()
        case .reopen: ws.reopenClosedTab()
        case .library: NotificationCenter.default.post(name: .joeToepShowLibrary, object: nil)
        }
    }
}
extension Notification.Name { static let joeToepShowLibrary = Notification.Name("JoeToepShowLibraryV34") }

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        QuickAction.perform(shortcutItem.type); completionHandler(true)
    }
}
#endif
