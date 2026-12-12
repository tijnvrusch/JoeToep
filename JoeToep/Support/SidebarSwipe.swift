// V29 (Mac): met twee vingers opzij vegen over de zijbalk wisselt van Space, zoals in Arc.
// V29.2: de zijbalk volgt je vingers (met weerstand), je voelt een tikje als de drempel gepasseerd is,
// en pas bij loslaten wordt gewisseld; niet ver genoeg = terugveren.
// V29.3: de buur-Space schuift als pagina live mee en de veer neemt je vaart over (zie SpacePager.swift).
#if os(macOS)
import AppKit
import SwiftUI

/// Telt één veeg op en beslist hooguit één keer per gebaar (testbaar zonder trackpad).
struct SwipeCounter {
    private(set) var x = 0.0, y = 0.0, fired = false
    mutating func begin() { x = 0; y = 0; fired = false }
    /// +1 = volgende Space, −1 = vorige, 0 = nog niets.
    mutating func add(dx: Double, dy: Double, threshold: Double = 55) -> Int {
        x += dx; y += dy
        guard !fired, abs(x) > threshold, abs(x) > abs(y) * 1.6 else { return 0 }
        fired = true
        return x < 0 ? 1 : -1
    }
    var horizontal: Bool { abs(x) > 6 && abs(x) > abs(y) * 1.4 }
}

struct SidebarSwipe: NSViewRepresentable {
    /// V29.3: de pagina's (actieve + buur-Space) die met je vingers meeschuiven.
    let pager: SpacePagerModel
    /// Wisselen naar de buur-Space (+1 / −1).
    let switchTo: (Int) -> Void
    func makeNSView(context: Context) -> Catcher { Catcher(pager: pager, switchTo: switchTo) }
    func updateNSView(_ view: Catcher, context: Context) { view.pager = pager; view.switchTo = switchTo }
    final class Catcher: NSView {
        var pager: SpacePagerModel
        var switchTo: (Int) -> Void
        private var monitor: Any?
        private var active = false, felt = false
        /// V29.3: laatste stapjes (tijd, dx) om je vaart bij het loslaten te meten.
        private var recent: [(t: TimeInterval, dx: CGFloat)] = []
        init(pager: SpacePagerModel, switchTo: @escaping (Int) -> Void) {
            self.pager = pager; self.switchTo = switchTo; super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        /// Vaart in punten per seconde over de laatste ~80 ms.
        private var velocity: CGFloat {
            guard let last = recent.last else { return 0 }
            let window = recent.filter { last.t - $0.t <= 0.08 }
            guard let first = window.first, window.count > 1 else { return 0 }
            let dt = max(0.008, last.t - first.t)
            return window.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(dt)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.hasPreciseScrollingDeltas, event.window === self.window else { return event }
                // Uitloop na het loslaten: slikken als wij het gebaar hadden, anders gewoon doorgeven.
                guard event.momentumPhase.isEmpty else { return self.active ? nil : event }
                if event.phase == .began {
                    guard self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { self.active = false; return event }
                    self.pager.width = max(1, self.bounds.width)
                    self.pager.begin(); self.active = true; self.felt = false; self.recent.removeAll()
                }
                guard self.active else { return event }
                if event.phase == .ended || event.phase == .cancelled {
                    let wasOurs = self.pager.isHorizontal
                    if event.phase == .ended { self.pager.end(velocity: self.velocity, switchTo: self.switchTo) } else { self.pager.cancel() }
                    self.active = wasOurs   // dan ook de uitloop erna slikken
                    return wasOurs ? nil : event
                }
                self.recent.append((event.timestamp, event.scrollingDeltaX))
                if self.recent.count > 12 { self.recent.removeFirst(self.recent.count - 12) }
                self.pager.add(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
                guard self.pager.isHorizontal else { return event }   // gewoon verticaal scrollen in de zijbalk
                if self.pager.passedThreshold != self.felt {
                    self.felt = self.pager.passedThreshold
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif
