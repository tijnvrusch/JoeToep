// V29 (Mac): met twee vingers opzij vegen over de zijbalk wisselt van Space, zoals in Arc.
// V29.2: de zijbalk volgt je vingers (met weerstand), je voelt een tikje als de drempel gepasseerd is,
// en pas bij loslaten wordt gewisseld; niet ver genoeg = terugveren.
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
    /// Hoe ver de inhoud nu meeschuift (punten); 0 = rust.
    let progress: (CGFloat) -> Void
    /// Einde van het gebaar: +1 / −1 = wisselen, 0 = terugveren.
    let finish: (Int) -> Void
    func makeNSView(context: Context) -> Catcher { Catcher(progress: progress, finish: finish) }
    func updateNSView(_ view: Catcher, context: Context) { view.progress = progress; view.finish = finish }
    final class Catcher: NSView {
        var progress: (CGFloat) -> Void
        var finish: (Int) -> Void
        private var monitor: Any?
        private var swipe = SpaceSwipe()
        private var active = false, felt = false
        init(progress: @escaping (CGFloat) -> Void, finish: @escaping (Int) -> Void) {
            self.progress = progress; self.finish = finish; super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
                    self.swipe.begin(); self.active = true; self.felt = false
                }
                guard self.active else { return event }
                if event.phase == .ended || event.phase == .cancelled {
                    let step = event.phase == .ended ? self.swipe.finish() : 0
                    let wasOurs = self.swipe.isHorizontal
                    self.finish(step)
                    self.swipe.begin()
                    return wasOurs ? nil : event
                }
                self.swipe.track(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
                guard self.swipe.isHorizontal else { return event }   // gewoon verticaal scrollen in de zijbalk
                self.progress(CGFloat(self.swipe.offset))
                if self.swipe.passedThreshold != self.felt {
                    self.felt = self.swipe.passedThreshold
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif
