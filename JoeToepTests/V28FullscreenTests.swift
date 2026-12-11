#if os(macOS)
import XCTest
import WebKit
@testable import JoeToep

/// V28: directe fullscreen — echte webview in een echt venster, honderden keren in en uit.
@MainActor
final class V28FullscreenTests: XCTestCase {
    private var window: NSWindow!
    private var host: WebHostNSView!
    private var web: WKWebView!

    override func setUp() async throws {
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = WebHostNSView(frame: window.contentView!.bounds); host.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(host)
        web = WKWebView(frame: .zero); host.adopt(web)
        window.orderFrontRegardless()
    }
    override func tearDown() async throws { window.close(); window = nil; host = nil; web = nil }

    func testEnterCoversScreenAndLeaveRestoresExactly() {
        let full = MacInstantFullscreen()
        XCTAssertTrue(full.enter(web))
        XCTAssertTrue(web.window is MacInstantFullscreen.StageWindow)
        XCTAssertEqual(web.window?.frame, window.screen?.frame)
        XCTAssertEqual(web.frame.size, window.screen?.frame.size)
        XCTAssertFalse(full.enter(web) && web.window === window, "second request changes nothing")
        full.leave()
        XCTAssertTrue(web.superview === host); XCTAssertEqual(web.frame, host.bounds)
        XCTAssertFalse(full.isActive); full.leave()
    }
    func test200CyclesAreFastAndLeakNothing() {
        let full = MacInstantFullscreen()
        var worst = 0.0, total = 0.0
        for _ in 0..<200 {
            autoreleasepool {
                let start = CACurrentMediaTime()
                XCTAssertTrue(full.enter(web)); full.leave()
                let took = CACurrentMediaTime() - start
                worst = max(worst, took); total += took
            }
        }
        print("V28 fullscreen in+out: gemiddeld \(Int(total / 200 * 1e6)) µs, slechtste \(Int(worst * 1e6)) µs")
        XCTAssertLessThan(total / 200, 0.05)
        XCTAssertTrue(web.superview === host)
        XCTAssertFalse(NSApp.windows.contains { $0 is MacInstantFullscreen.StageWindow && $0.isVisible })
    }
    func testClosingTheWindowEndsFullscreen() {
        let full = MacInstantFullscreen(); var asked = 0
        full.leavePage = { asked += 1 }
        XCTAssertTrue(full.enter(web)); window.close()
        XCTAssertFalse(full.isActive); XCTAssertEqual(asked, 1)
    }
    func testDetachedWebViewIsRefused() {
        web.removeFromSuperview()
        XCTAssertFalse(MacInstantFullscreen().enter(web))
    }
    /// De hele keten in echte WebKit: top layer, gebeurtenissen en schermvullende maat van de pagina.
    func testRealWebKitPageFillsTheViewport() async throws {
        let source = try XCTUnwrap(WebSession.bundledScript("instantFullscreen"))
        let config = WKWebViewConfiguration(); config.preferences.isElementFullscreenEnabled = true
        config.userContentController.addUserScript(WKUserScript(source: "window.JOETOEP_INSTANT_FS='youtube';\n" + source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 400), configuration: config); host.adopt(page)
        page.loadHTMLString("<body style='margin:0'><div style='transform:scale(.5);overflow:hidden;width:200px;height:100px'><div id=p style='width:50px;height:20px;padding:3px'></div></div><script>n=[];document.onfullscreenchange=()=>n.push(!!document.fullscreenElement)</script>", baseURL: URL(string: "https://www.youtube.com/test"))
        for _ in 0..<100 where (try? await page.evaluateJavaScript("document.readyState==='complete'&&!!document.getElementById('p')")) as? Bool != true { try await Task.sleep(for: .milliseconds(50)) }
        let inside = try await page.callAsyncJavaScript("const p=document.getElementById('p');await p.requestFullscreen();const r=p.getBoundingClientRect();return [r.left,r.top,r.width-innerWidth,r.height-innerHeight,document.fullscreenElement===p?1:0]", contentWorld: .page) as? [Double]
        XCTAssertEqual(inside, [0, 0, 0, 0, 1])
        let after = try await page.callAsyncJavaScript("await document.exitFullscreen();await 0;const p=document.getElementById('p');return [p.style.position,p.style.width,p.style.padding,String(p.hasAttribute('popover')),n.join()].join('|')", contentWorld: .page) as? String
        XCTAssertEqual(after, "|50px|3px|false|true,false")
    }
}
#endif
