//
//  HudTests.swift
//  Pythia for the Vision Pro: tests that use the app as a hand would
//
//  What Pythia shows inside a VR game (the numbers at the top of the view, and the panel they
//  open) cannot be reached by a script: it lives in a VR space, under the eyes. A debug switch
//  shows the same views in the library's window (`-pythia.debug.hud glance|open`; with
//  `-pythia.debug.hudPlace alone`, in a window with nothing else in it), and there the test
//  runner can do to them what a pinch does. It is the app's own half of a pinch that is tried
//  here. Where the eyes fall is the headset's half, and no simulator has eyes.
//
//  What a test's pinch can and cannot say, learnt the long way (2026-12-27): a pinch aimed at
//  a place in a thing (`coordinate(withNormalizedOffset:).tap()`) does not land where it is
//  aimed in this simulator. Tried in a window with nothing else in it, eight places in and
//  round the numbers answered yes and no by turns whatever stood there, and a place outside
//  them opened the panel. So nothing here is aimed: a thing is pinched as a whole (`tap()`),
//  which says that it is there and that pinching it does its work. Where on it a pinch
//  lands, in its margin or on a part that only shows under the eyes, is for the headset to
//  say; what the headset has said so far is written over `VRHudGlance`.
//
//  They exist because a look of the panel once went out in which the numbers were very hard to
//  pinch, and nothing had been pinched before it went.
//  Run with `tools/mbuild.sh vision-uitest`.
//

import XCTest

final class HudTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ more: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-pythia.debug.sampleHost", "YES", "-pythia.debug.sampleLibrary", "YES"] + more
        app.launch()
        return app
    }

    private func keepPicture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// The numbers are there, and pinched they open the panel, each time: three times over,
    /// with the panel put away between.
    func testTheNumbersOpenThePanel() {
        let app = launch(["-pythia.debug.hud", "glance", "-pythia.debug.hudPlace", "alone"])
        let numbers = app.descendants(matching: .any)["vr-glance"]
        XCTAssertTrue(numbers.waitForExistence(timeout: 40), "the numbers are not there")
        print("PYTHIA-UITEST the numbers are at \(numbers.frame)")
        keepPicture("numbers at rest")
        let putAway = app.buttons["Put away"]
        for time in 1...3 {
            numbers.tap()
            XCTAssertTrue(putAway.waitForExistence(timeout: 6), "pinched for time \(time), the numbers did not open the panel")
            if time == 1 { keepPicture("panel") }
            putAway.tap()
            XCTAssertTrue(numbers.waitForExistence(timeout: 6), "putting the panel away did not bring the numbers back")
        }
    }

    /// The panel's own controls take a pinch: a choice, the switch in the bar under the plate,
    /// the way to the hold page and back, and the way out.
    func testThePanelsControlsTakeAPinch() {
        let app = launch(["-pythia.debug.hud", "open"])
        let putAway = app.buttons["Put away"]
        XCTAssertTrue(putAway.waitForExistence(timeout: 40), "the panel is not there")

        // A choice: whichever of the two is not chosen now. (It is kept between runs.)
        let hands = app.buttons["My hands"], nothing = app.buttons["Nothing: VR only"]
        XCTAssertTrue(hands.exists && nothing.exists, "the choice of what is shown over the game is not there")
        let first = hands.isSelected ? nothing : hands
        let second = hands.isSelected ? hands : nothing
        first.tap()
        XCTAssertTrue(first.isSelected, "a pinch on a choice did not choose it")
        second.tap()
        XCTAssertTrue(second.isSelected, "a pinch on the other choice did not choose it")

        // The switch in the bar: on to off or off to on, and back.
        let pads = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Stick pads")).firstMatch
        XCTAssertTrue(pads.exists, "the stick pads switch is not there")
        let was = "\(pads.value ?? "")"
        pads.tap()
        XCTAssertNotEqual("\(pads.value ?? "")", was, "a pinch on the switch did not change it")
        pads.tap()
        XCTAssertEqual("\(pads.value ?? "")", was)

        // To the hold page and back.
        app.buttons["Set how my hands hold things"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 6), "the hold page did not open")
        keepPicture("hold page")
        app.buttons["Back"].tap()
        XCTAssertTrue(putAway.waitForExistence(timeout: 6), "the way back from the hold page did nothing")

        putAway.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vr-glance"].waitForExistence(timeout: 6), "the way out left the panel up")
    }

    /// A choice that waits for the game's next start says so and offers the restart; taken, the
    /// panel is put away for it.
    func testAChoiceThatWaitsOffersTheRestart() {
        let app = launch(["-pythia.debug.hud", "open", "-pythia.debug.vrRestart", "YES", "-pythia.debug.vrInput", "controllers"])
        let restart = app.buttons["vr-restart"]
        XCTAssertTrue(restart.waitForExistence(timeout: 40), "the restart is not offered")
        XCTAssertTrue(app.staticTexts["Restart the game to use this"].exists)
        keepPicture("restart offered")
        restart.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vr-glance"].waitForExistence(timeout: 6), "taking the restart left the panel up")
    }
}
