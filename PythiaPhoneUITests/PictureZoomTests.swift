//
//  PictureZoomTests.swift
//  Pythia for iPhone and the Duo: tests that use the app as a hand would
//
//  A pinch is the one thing no script can do to a simulator, and the test runner can: its two
//  fingers meet the app as built, the gesture and whatever else is listening for touches on
//  the game's screen. Run with `tools/mbuild.sh phone-uitest` or `duo-uitest`, on the
//  project's own simulators. Nothing here asks a PC anything: the game is the stand-in one.
//

import XCTest

final class PictureZoomTests: XCTestCase {
    private static let fit = "Whole picture shown"
    private static let fill = "Fills the screen"

    /// Into the stand-in game, on its side, with no cover over the picture.
    private func startGame() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-pythia.debug.sampleHost", "YES", "-pythia.debug.sampleLibrary", "YES",
                               "-pythia.debug.phoneStream", "YES", "-pythia.debug.fakeStream", "YES",
                               "-pythia.debug.landscape", "YES", "-pythia.debug.coverState", "none",
                               // The word after a pinch is up for a second: held here, to be found.
                               "-pythia.debug.zoomNoteSeconds", "4"]
        app.launch()
        return app
    }

    private func picture(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["game-picture"]
    }

    /// Waits for the picture to say `words`, and says what it said instead when it does not.
    private func expect(_ words: String, of picture: XCUIElement, _ when: String) {
        let said = NSPredicate(format: "value == %@", words)
        let waited = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: said, object: picture)], timeout: 4)
        XCTAssertEqual(waited, .completed, "\(when): the picture says \"\(picture.value as? String ?? "nothing")\", not \"\(words)\"")
    }

    /// The word shown after a pinch, by what it says to VoiceOver.
    private func word(_ said: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", said)).firstMatch
    }

    /// Keeps a picture of the screen with the test's results, under `name`.
    private func keepPicture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Tries one pinch, and skips the test where it does not arrive. The Duo's simulator (two
    /// screens) hands the app a tap always, but the two fingers of the runner's pinch only
    /// some of the time: on 2026-12-27 they arrived with the phone on its side one way round
    /// and never the other, with the same build, while the iPhone's simulator took every one.
    /// Where a pinch cannot be made it cannot be tried, and saying so is better than failing
    /// for it; on a simulator with one screen a pinch that does nothing is a failure.
    private func skipUnlessPinchesArrive(at picture: XCUIElement) throws {
        let before = picture.value as? String ?? "?"
        picture.pinch(withScale: before == Self.fit ? 2 : 0.5, velocity: before == Self.fit ? 1 : -1)
        let waited = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: picture)], timeout: 3)
        guard waited != .completed else { return }
        try XCTSkipIf(XCUIScreen.screens.count > 1,
                      "this simulator has two screens and, this way round, does not hand the app a two-finger gesture; a tap it does")
        XCTFail("a pinch on the picture did nothing: it still says \"\(before)\"")
    }

    func testPinchGoesBetweenTheWholePictureAndTheWholeScreen() throws {
        let app = startGame()
        let picture = picture(in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 30), "the game's screen never came up")
        try skipUnlessPinchesArrive(at: picture)

        // Where the runner thinks things are, for when a simulator's fingers miss.
        print("PYTHIA-UITEST screens \(XCUIScreen.screens.count), main screen \(XCUIScreen.main.screenshot().image.size), app \(app.frame), picture \(picture.frame)")

        // The pinches come while the game's controls are away: with them up, on a small screen
        // one of the runner's two fingers comes down on the controls and is theirs, not the
        // picture's (the Duo's cover screen, 2026-12-27).

        // Fingers together: the whole picture, wherever it began. (On the picture's own
        // element, which stops at the system's insets: see testTouchesUnderTheInsets.)
        picture.pinch(withScale: 0.5, velocity: -1)
        // The word for it shows.
        XCTAssertTrue(word("Whole picture shown", in: app).waitForExistence(timeout: 3),
                      "nothing said which size the pinch in left the picture at")
        keepPicture("after-pinch-in")
        expect(Self.fit, of: picture, "after a pinch in")

        // Fingers apart: the whole screen.
        picture.pinch(withScale: 2, velocity: 1)
        XCTAssertTrue(word("Picture fills the screen", in: app).waitForExistence(timeout: 3),
                      "nothing said which size the pinch out left the picture at")
        keepPicture("after-pinch-out")
        expect(Self.fill, of: picture, "after a pinch out")

        // And again where it already is: it stays.
        picture.pinch(withScale: 2, velocity: 1)
        expect(Self.fill, of: picture, "after a second pinch out")

        // A pinch that hardly moves changes nothing.
        picture.pinch(withScale: 0.99, velocity: -0.2)
        expect(Self.fill, of: picture, "after a pinch that hardly moved")

        // A tap still brings the game's controls up.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertTrue(app.buttons["Leave"].waitForExistence(timeout: 4), "a tap no longer brings the controls up")
    }

    /// The choice is kept: made, the app closed and opened again, and it is as it was left.
    func testTheChoiceIsKept() throws {
        var app = startGame()
        var picture = picture(in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 30), "the game's screen never came up")
        try skipUnlessPinchesArrive(at: picture)
        picture.pinch(withScale: 0.5, velocity: -1)
        expect(Self.fit, of: picture, "after a pinch in")

        app.terminate()
        app = startGame()
        picture = self.picture(in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 30), "the game's screen never came up the second time")
        expect(Self.fit, of: picture, "started again after choosing the whole picture")

        // Put back as it is with nothing chosen on a screen the game fills: the whole screen.
        picture.pinch(withScale: 2, velocity: 1)
        expect(Self.fill, of: picture, "after a pinch out")
    }

    /// The strips of the screen under the system's insets (the Duo's status column, the foot)
    /// belong to the game's screen too: a tap there brings the controls up. Whether a pinch
    /// with a finger there counts is said, not insisted on: the Duo's simulator does not hand
    /// the app the second finger of the runner's widest pinch, wherever the app listens.
    func testTouchesUnderTheInsets() {
        let app = startGame()
        let picture = picture(in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 30), "the game's screen never came up")
        let inset = picture.frame.minX - app.frame.minX
        print("PYTHIA-UITEST the side inset is \(inset) pt")

        // A pinch across the whole of the app, its fingers wherever the runner puts them, and
        // before anything else is on the screen for a finger to land on.
        let before = picture.value as? String ?? "?"
        app.pinch(withScale: before == Self.fit ? 2 : 0.5, velocity: before == Self.fit ? 1 : -1)
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: picture)], timeout: 3)
        let after = picture.value as? String ?? "?"
        print("PYTHIA-UITEST a pinch across the whole screen: \(before) -> \(after)")

        if inset > 12 {
            // Near the top of the strip: half way down a phone's is its camera's island, which
            // keeps a touch for itself.
            app.coordinate(withNormalizedOffset: CGVector(dx: Double(inset / 2 / app.frame.width), dy: 0.18)).tap()
            XCTAssertTrue(app.buttons["Leave"].waitForExistence(timeout: 4), "a tap under the side inset does not bring the controls up")
        }
        // Back as it was found.
        if after != before {
            picture.pinch(withScale: before == Self.fit ? 0.5 : 2, velocity: before == Self.fit ? -1 : 1)
        }
    }
}
