// V29 — Vensters die een website mag openen: bevestigen, invullen, inloggen (HTTP) en een bestand kiezen.
// Elke vraag wordt altijd beantwoord (anders blijft de pagina hangen); een tab op de achtergrond krijgt "nee".
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum PageDialog {
    struct Field { var placeholder: String; var value = ""; var secure = false }
    /// `done(nil)` = geannuleerd of niet te tonen.
    static func ask(in web: WKWebView, title: String, message: String, fields: [Field] = [], ok: String = "OK", done: @escaping ([String]?) -> Void) {
        #if os(macOS)
        guard let window = web.window else { done(nil); return }
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = message
        alert.addButton(withTitle: ok); alert.addButton(withTitle: "Cancel")
        let inputs = fields.map { f -> NSTextField in
            let input = f.secure ? NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24)) : NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            input.placeholderString = f.placeholder; input.stringValue = f.value
            return input
        }
        if !inputs.isEmpty {
            let height = CGFloat(inputs.count) * 32 - 8
            let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: height))
            for (i, input) in inputs.enumerated() { input.frame.origin.y = height - 24 - CGFloat(i) * 32; box.addSubview(input) }
            alert.accessoryView = box
            alert.window.initialFirstResponder = inputs[0]
            for (a, b) in zip(inputs, inputs.dropFirst()) { a.nextKeyView = b }
        }
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn ? inputs.map(\.stringValue) : nil) }
        #else
        guard var top = web.window?.rootViewController else { done(nil); return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !(top is UIAlertController) else { done(nil); return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        for f in fields {
            alert.addTextField { $0.placeholder = f.placeholder; $0.text = f.value; $0.isSecureTextEntry = f.secure; $0.autocapitalizationType = .none }
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done(nil) })
        alert.addAction(UIAlertAction(title: ok, style: .default) { [weak alert] _ in done(alert?.textFields?.map { $0.text ?? "" } ?? []) })
        top.present(alert, animated: true)
        #endif
    }
}
