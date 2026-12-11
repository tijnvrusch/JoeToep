// V29 (Mac): met twee vingers opzij vegen over de zijbalk wisselt van Space, zoals in Arc.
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
    let step: (Int) -> Void
    func makeNSView(context: Context) -> Catcher { Catcher(step: step) }
    func updateNSView(_ view: Catcher, context: Context) { view.step = step }
    final class Catcher: NSView {
        var step: (Int) -> Void
        private var monitor: Any?
        private var counter = SwipeCounter()
        init(step: @escaping (Int) -> Void) { self.step = step; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.hasPreciseScrollingDeltas, event.window === self.window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                if event.phase == .began { self.counter.begin() }
                // Uitloop na het loslaten telt niet mee.
                guard event.momentumPhase.isEmpty else { return self.counter.fired ? nil : event }
                let move = self.counter.add(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
                if move != 0 { self.step(move) }
                return self.counter.horizontal ? nil : event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif
