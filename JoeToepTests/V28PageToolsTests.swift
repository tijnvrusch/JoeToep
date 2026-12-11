import XCTest
import WebKit
@testable import JoeToep

/// V28: tab dempen en leesweergave in echte WebKit.
@MainActor
final class V28PageToolsTests: XCTestCase {
    private func page(_ html: String) async throws -> WKWebView {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        web.loadHTMLString(html, baseURL: URL(string: "https://example.com/"))
        for _ in 0..<200 where (try? await web.evaluateJavaScript("document.readyState==='complete'&&!!document.body.firstChild")) as? Bool != true { try await Task.sleep(for: .milliseconds(25)) }
        return web
    }
    private func js(_ web: WKWebView, _ s: String) async throws -> String { try await web.callAsyncJavaScript("return String(await (async()=>{\(s)})())", contentWorld: .page) as? String ?? "nil" }

    func testMuteRemembersWhatWasAlreadyMutedAndCatchesLateVideos() async throws {
        let web = try await page("<video id=a></video><video id=b muted></video>")
        _ = try await web.evaluateJavaScript(WebSession.muteScript(true))
        let on = try await js(web, "const c=document.createElement('video');c.id='c';document.body.append(c);await new Promise(r=>setTimeout(r,50));a.muted=false;await new Promise(r=>setTimeout(r,100));return [a.muted,b.muted,c.muted]")
        XCTAssertEqual(on, "true,true,true", "new videos and a site that unmutes itself stay silent")
        _ = try await web.evaluateJavaScript(WebSession.muteScript(true))
        _ = try await web.evaluateJavaScript(WebSession.muteScript(false))
        let off = try await js(web, "await new Promise(r=>setTimeout(r,50));return [a.muted,b.muted,c.muted]")
        XCTAssertEqual(off, "false,true,false", "a video that was already muted stays muted")
    }
    func testReaderOpensClosesAndLeavesThePageUntouched() async throws {
        let text = String(repeating: "Dit is een lange alinea met genoeg tekst voor de leesweergave. ", count: 8)
        let web = try await page("<h1>Titel</h1><nav><p>menu</p></nav><article><p>\(text)</p><p>\(text)</p><script>1</script><form><input></form></article>")
        let before = try await js(web, "return document.body.innerHTML.length")
        let open = try await web.evaluateJavaScript(WebSession.readerScript) as? Int
        XCTAssertEqual(open, 1)
        let inside = try await js(web, "const r=document.getElementById('joetoep-reader');return [r.querySelector('h1').textContent,r.querySelectorAll('p').length,r.querySelectorAll('script,form,nav').length]")
        XCTAssertEqual(inside, "Titel,2,0")
        let close = try await web.evaluateJavaScript(WebSession.readerScript) as? Int
        XCTAssertEqual(close, 0)
        let after = try await js(web, "return document.body.innerHTML.length"); XCTAssertEqual(after, before)
        let short = try await page("<p>kort</p>")
        let none = try await short.evaluateJavaScript(WebSession.readerScript) as? Int
        XCTAssertEqual(none, -1)
    }
}
