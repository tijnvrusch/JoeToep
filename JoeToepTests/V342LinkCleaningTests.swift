import XCTest
@testable import JoeToep

/// V34.2: volgcodes uit een adres halen mag de rest van het adres niet veranderen.
final class V342LinkCleaningTests: XCTestCase {
    private func clean(_ text: String) throws -> String { TrackingParameters.clean(try XCTUnwrap(URL(string: text))).absoluteString }

    func testTheRestOfTheAddressStaysExactlyTheSame() throws {
        // %2B is een plusteken; een kale + betekent voor de site een spatie. Zo werd een inlog- of bevestigingslink ongeldig.
        XCTAssertEqual(try clean("https://site.nl/verify?email=sam%2Bnews%40x.nl&token=a%2Bb%2Fc%3D&utm_source=mail"),
                       "https://site.nl/verify?email=sam%2Bnews%40x.nl&token=a%2Bb%2Fc%3D")
        XCTAssertEqual(try clean("https://site.nl/a?utm_medium=x&leeg&q=twee%20woorden#kop"), "https://site.nl/a?leeg&q=twee%20woorden#kop")
        XCTAssertEqual(try clean("https://site.nl/a?utm%5Fsource=x&b=1"), "https://site.nl/a?b=1")
    }
    func testShortCodesAreOnlyTrackingOnYouTubeAndSpotify() throws {
        for same in ["https://forum.nl/showthread.php?t=12&pp=40&page=3", "https://app.nl/?feature=agenda", "https://nietyoutube.com/a?si=1"] { XCTAssertEqual(try clean(same), same) }
        XCTAssertEqual(try clean("https://m.youtube.com/watch?v=abc&pp=ygU&si=1&feature=share"), "https://m.youtube.com/watch?v=abc")
        XCTAssertEqual(try clean("https://youtu.be/abc?si=1"), "https://youtu.be/abc")
        XCTAssertEqual(try clean("https://open.spotify.com/track/1?si=2"), "https://open.spotify.com/track/1")
    }
}
