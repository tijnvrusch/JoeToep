#if os(macOS)
import XCTest
import WebKit
@testable import JoeToep

/// V28: het venster staat zelf al in macOS-fullscreen (eigen Space). De video moet er zonder Space-wissel overheen,
/// en daarna moet het venster gewoon fullscreen blijven staan. Schakelt echt van Space → alleen op verzoek:
/// TEST_RUNNER_JOETOEP_SPACE_TEST=1 xcodebuild test -only-testing:JoeToepTests/V28SpaceFullscreenTests
@MainActor
final class V28SpaceFullscreenTests: XCTestCase {
    func testInstantFullscreenInsideAFullscreenSpace() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["JOETOEP_SPACE_TEST"] == "1", "schakelt van Space; alleen op verzoek")
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 900, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.collectionBehavior = [.fullScreenPrimary]
        let host = WebHostNSView(frame: window.contentView!.bounds); host.autoresizingMask = [.width, .height]; window.contentView!.addSubview(host)
        let web = WKWebView(frame: .zero); host.adopt(web)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        let begin = CACurrentMediaTime(); window.toggleFullScreen(nil)
        for _ in 0..<100 where !window.styleMask.contains(.fullScreen) || !window.isOnActiveSpace { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(1.2))
        print("V28 macOS-fullscreen (Space-animatie): \(Int((CACurrentMediaTime() - begin - 1.2) * 1000)) ms")
        XCTAssertTrue(window.styleMask.contains(.fullScreen))
        let full = MacInstantFullscreen(); var worst = 0.0
        for _ in 0..<50 {
            let t = CACurrentMediaTime(); XCTAssertTrue(full.enter(web))
            XCTAssertTrue(web.window?.isOnActiveSpace == true, "zelfde Space"); XCTAssertTrue(web.window?.isVisible == true)
            XCTAssertEqual(web.window?.frame, window.screen?.frame)
            full.leave(); worst = max(worst, CACurrentMediaTime() - t)
            XCTAssertTrue(window.styleMask.contains(.fullScreen), "eigen venster blijft fullscreen"); XCTAssertTrue(web.superview === host)
            await Task.yield()
        }
        XCTAssertLessThan(worst, 0.1, "erin en eruit: slechtste \(worst * 1000) ms")
        let note = XCTAttachment(string: "slechtste in+uit \(worst * 1000) ms"); note.name = "tijd"; note.lifetime = .keepAlways; add(note)
        window.toggleFullScreen(nil)
        for _ in 0..<60 where window.styleMask.contains(.fullScreen) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(1)); window.close()
    }
}
#endif
