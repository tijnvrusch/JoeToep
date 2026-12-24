// V32 — het zoekveld op iPhone en iPad, rechtstreeks op UITextField.
// SwiftUI's TextField kreeg de laatste letter van een los toetsenbord of toetsenbord-app soms te laat en zette bij het
// hertekenen een oude stand terug: het veld toonde "otter", JoeToep zocht op "otte", of de letter verdween helemaal.
// Hier is het veld zelf de waarheid: elke wijziging gaat direct naar buiten, en alleen een wijziging van buiten
// (wissen, aanvullen, ander adres) wordt teruggeschreven.
// V34: ook een hertekening met oude tekst telt niet als wijziging van buiten (zie TextEcho).
#if os(iOS)
import SwiftUI
import UIKit

struct CommandTextField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var selectAllOnBegin = false
    var onSubmit: () -> Void
    /// Geeft true terug als de toets is afgehandeld.
    var onKey: (Key) -> Bool
    enum Key { case tab, up, down, right, escape, deleteWhenEmpty }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Field {
        let f = Field()
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        f.font = .systemFont(ofSize: 19)
        f.autocorrectionType = .no; f.autocapitalizationType = .none; f.spellCheckingType = .no
        f.smartDashesType = .no; f.smartQuotesType = .no   // "--" en aanhalingstekens blijven zoals getypt
        f.keyboardType = .webSearch; f.returnKeyType = .go; f.enablesReturnKeyAutomatically = false
        f.accessibilityIdentifier = "commandBar.field"
        f.setContentHuggingPriority(.defaultLow, for: .horizontal); f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.text = text
        return f
    }
    func updateUIView(_ f: Field, context: Context) {
        let c = context.coordinator; c.parent = self
        f.onKey = { [weak c] key in c?.parent.onKey(key) ?? false }
        if f.placeholder != placeholder { f.placeholder = placeholder }
        // Alleen terugschrijven wat echt van buiten kwam, en nooit midden in een half teken (Japans, dode toetsen).
        guard f.markedTextRange == nil else { return }
        if c.echo.shouldWrite(text) { if f.text != text { f.text = text } }
        else if f.text != text { c.checkLater(f) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: max(24, uiView.intrinsicContentSize.height))
    }

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CommandTextField
        /// Wat het veld zelf doorgaf of kreeg.
        var echo: TextEcho
        private var check: DispatchWorkItem?
        init(_ p: CommandTextField) { parent = p; echo = TextEcho(p.text) }
        @objc func changed(_ f: UITextField) { push(f) }
        private func push(_ f: UITextField) {
            let now = f.text ?? ""
            echo.typed(now)
            if parent.text != now { parent.text = now }
        }
        /// Vangnet: staat er na een rustig moment buiten het veld toch iets anders, dan wint dat.
        func checkLater(_ f: UITextField) {
            check?.cancel()
            let before = f.text
            let work = DispatchWorkItem { [weak self, weak f] in
                guard let self, let f, f.markedTextRange == nil, f.text == before, self.parent.text != f.text else { return }
                self.echo.reset(self.parent.text); f.text = self.parent.text
            }
            check = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
        func textFieldDidBeginEditing(_ f: UITextField) {
            if parent.selectAllOnBegin { DispatchQueue.main.async { f.selectAll(nil) } }
        }
        func textFieldShouldReturn(_ f: UITextField) -> Bool {
            push(f)
            // Eén tel later, zodat de lijst de laatste letter al kent.
            DispatchQueue.main.async { self.parent.onSubmit() }
            return false
        }
    }

    final class Field: UITextField {
        var onKey: ((Key) -> Bool)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // Tijdens de overgang weigert UIKit de focus soms; daarom een paar keer proberen.
            for delay in [0.0, 0.15, 0.45] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.window != nil, !self.isFirstResponder else { return }
                    self.becomeFirstResponder()
                }
            }
        }
        override func deleteBackward() {
            if (text ?? "").isEmpty, onKey?(.deleteWhenEmpty) == true { return }
            super.deleteBackward()
        }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if let key = presses.first?.key, key.modifierFlags.intersection([.command, .alternate, .control, .shift]).isEmpty {
                let atEnd = selectedTextRange.map { $0.isEmpty && compare($0.end, to: endOfDocument) == .orderedSame } ?? false
                let mapped: Key? = switch key.keyCode {
                case .keyboardTab: .tab
                case .keyboardUpArrow: .up
                case .keyboardDownArrow: .down
                case .keyboardRightArrow: atEnd ? .right : nil
                case .keyboardEscape: .escape
                default: nil
                }
                if let mapped, onKey?(mapped) == true { return }
            }
            super.pressesBegan(presses, with: event)
        }
    }
}
#endif
