//
//  VRSettingsTests.swift
//  Pythia for the Vision Pro: tests that use the app as a hand would
//
//  The HUD's settings in the library, and a VR game's own settings, against a
//  stand-in PC (`-pythia.debug.vrPC`, VRStandInPC) in a made-up library, so that nothing real is
//  asked or changed. Run with `tools/mbuild.sh vision-uitest`.
//

import XCTest

final class VRSettingsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// `lookingAt` stands in for the eyes: the Options button of a cover is there, and takes a
    /// tap, only while the cover is looked at.
    private func launch(_ more: [String] = [], lookingAt game: String = "Cinder & Crown", pc: String = "new") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-pythia.debug.sampleHost", "YES", "-pythia.debug.sampleLibrary", "YES",
                               "-pythia.debug.vrOn", "YES", "-pythia.debug.vrHome", "YES", "-pythia.debug.vrPC", pc,
                               "-pythia.debug.liftGame", game] + more
        app.launch()
        return app
    }

    /// Stands still for a moment and says so in the log: pictures are taken from outside
    /// (`simctl io screenshot`), as this simulator gives a test an empty one.
    private func hold(_ name: String) {
        print("PYTHIA-UITEST look: \(name)")
        Thread.sleep(forTimeInterval: 2.5)
    }

    private func waitFor(_ element: XCUIElement, _ format: String, _ value: String, _ message: String) {
        let there = expectation(for: NSPredicate(format: format, value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [there], timeout: 8), .completed, message)
    }

    private func choice(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["vr-choice-\(name)"].firstMatch
    }

    /// A game's options, by the button at its cover's corner. (The long pinch opens the same
    /// list, but a test's long press opens no menu in this simulator.)
    private func openOptions(of game: String, in app: XCUIApplication) {
        let cover = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", game)).firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 40), "\(game) is not in the library")
        let its = cover.frame
        let button = app.buttons.matching(identifier: "Options").allElementsBoundByIndex.first { its.contains($0.frame) }
        XCTAssertNotNil(button, "\(game)'s cover has no Options button")
        button?.tap()
        XCTAssertTrue(app.buttons["Hide from Library"].waitForExistence(timeout: 8), "\(game)'s options did not open")
    }

    private func openSettings(of game: String, in app: XCUIApplication) {
        openOptions(of: game, in: app)
        hold("options of \(game)")
        let item = app.buttons["VR Settings"]
        XCTAssertTrue(item.exists, "\(game)'s options have no VR Settings")
        item.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10), "\(game)'s settings did not open")
    }

    private func choose(_ word: String, for name: String, in app: XCUIApplication) {
        choice(name, in: app).tap()
        let option = app.buttons[word]
        XCTAssertTrue(option.waitForExistence(timeout: 6), "\(word) is not offered for \(name)")
        option.tap()
    }

    /// The bar's HUD button opens the HUD's settings, and what is switched there is kept. There
    /// is no second switch in the bar, and Refresh is a button and no menu.
    func testTheHudIsSwitchedInItsSettings() {
        let app = launch()
        let hud = app.buttons["hud-settings"].firstMatch
        XCTAssertTrue(hud.waitForExistence(timeout: 40), "the HUD's settings are not in the bar")
        XCTAssertTrue(app.buttons["Refresh"].exists, "there is no Refresh button")
        XCTAssertFalse(app.buttons["Library options"].exists)
        hold("the bar")
        app.buttons["Refresh"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Refresh"].exists, "Refresh opened something")
        hud.tap()
        let shows = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Show the HUD")).firstMatch
        XCTAssertTrue(shows.waitForExistence(timeout: 10), "the HUD's settings did not open")
        let was = "\(shows.value ?? "")"
        let turned = was == "1" ? "0" : "1"
        shows.tap()
        waitFor(shows, "value == %@", turned, "a pinch did not switch the HUD")
        hold("HUD settings")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 6))
        hud.tap()
        XCTAssertTrue(shows.waitForExistence(timeout: 10))
        XCTAssertEqual("\(shows.value ?? "")", turned, "what was switched was not kept")
        shows.tap()
        waitFor(shows, "value == %@", was, "it could not be switched back")
    }

    /// What is set for one game is that game's: there the next time, and not another's.
    func testAGameKeepsItsOwn() {
        let app = launch()
        openSettings(of: "Cinder & Crown", in: app)
        XCTAssertTrue(choice("controller_model", in: app).waitForExistence(timeout: 8))
        hold("a game with nothing of its own")
        choose("Hidden", for: "controller_model", in: app)
        choose("PlayStation", for: "controller_like", in: app)
        hold("a game with two of its own")
        app.buttons["Done"].tap()
        openSettings(of: "Cinder & Crown", in: app)
        let own = choice("controller_model", in: app)
        XCTAssertTrue(own.waitForExistence(timeout: 8))
        XCTAssertTrue(words(of: own).contains("Hidden"), "the game's own was not kept: \(words(of: own))")
        app.buttons["Done"].tap()
        // Every game's default is as it was.
        app.descendants(matching: .any)["hud-settings"].firstMatch.tap()
        let every = choice("controller_model", in: app)
        XCTAssertTrue(choice("input", in: app).waitForExistence(timeout: 10))
        choice("input", in: app).swipeUp()      // the rows further down are only made once they are near
        XCTAssertTrue(every.waitForExistence(timeout: 6))
        hold("the default for every game")
        XCTAssertTrue(words(of: every).contains("Shown"), "one game's choice became every game's: \(words(of: every))")
    }

    private func words(of element: XCUIElement) -> String { "\(element.label) \(element.value ?? "")" }

    /// How a game's hands hold things is said, and can be put back.
    func testAGamesHoldIsForgotten() {
        let app = launch(["-pythia.debug.vrHoldOf", "8000002"])
        openSettings(of: "Cinder & Crown", in: app)
        XCTAssertTrue(app.staticTexts["Set for this game."].waitForExistence(timeout: 8), "the game's hold is not said to be its own")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Reset")).firstMatch.tap()
        let sure = app.buttons["Reset to Default"]
        XCTAssertTrue(sure.waitForExistence(timeout: 6))
        hold("asked before a hold is forgotten")
        sure.tap()
        XCTAssertTrue(app.staticTexts["Set it in the game: Hold, in the HUD."].waitForExistence(timeout: 8), "the hold is still the game's own")
    }

    /// A game that does not play in VR has nothing of this in its options.
    func testAFlatGameHasNoVRSettings() {
        let app = launch(lookingAt: "Brightwater Rally")
        openOptions(of: "Brightwater Rally", in: app)
        XCTAssertFalse(app.buttons["VR Settings"].exists)
    }

    /// A PC from before settings were kept by game: said, and nothing there to be set by mistake.
    func testAnOlderPCIsSaidToBeOlder() {
        let app = launch(pc: "old")
        openSettings(of: "Cinder & Crown", in: app)
        XCTAssertTrue(app.staticTexts["Update Pythia Host"].waitForExistence(timeout: 10))
        XCTAssertFalse(choice("controller_model", in: app).exists)
        hold("an older PC")
    }

    /// A PC that does not answer: said, with a way to ask again.
    func testASilentPCIsSaidToBeSilent() {
        let app = launch(pc: "silent")
        let settings = app.descendants(matching: .any)["hud-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 40))
        settings.tap()
        // (The row reads as one button: what is wrong, and what to do.)
        let again = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Try Again")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        hold("a silent PC")
    }
}
