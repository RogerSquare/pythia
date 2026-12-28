//
//  LibraryRailTests.swift
//  Pythia for iPhone and the Duo: tests that use the app as a hand would
//
//  The Duo's sideways grid keeps its controls in the status column: the way back to the row
//  and one button for the kinds of game. They stand outside the area the system calls safe,
//  beside the system's own things, so whether a finger reaches them there is worth a finger.
//  Run with `tools/mbuild.sh duo-uitest`. On a simulator with no status column (an iPhone)
//  the grid keeps its strip across the top and this is skipped.
//

import XCTest

final class LibraryRailTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The grid's head: the kind on show, then its count. Found by how it begins.
    private func head(_ kind: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", kind + ",")).firstMatch
    }

    /// One of the kinds in the list the button opens ("Favorites (6)").
    private func choice(_ kind: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", kind + " (")).firstMatch
    }

    func testTheKindsButtonAndTheWayBackInTheSideColumn() throws {
        let app = XCUIApplication()
        // (No kind is asked for here: a launch argument would be read back in place of the
        // one the app has just kept, and the grid would seem never to change.)
        app.launchArguments = ["-pythia.debug.sampleHost", "YES", "-pythia.debug.sampleLibrary", "YES",
                               "-pythia.debug.sampleOwned", "YES", "-pythia.debug.landscape", "YES",
                               "-pythia.debug.phoneGrid", "YES"]
        app.launch()

        let kinds = app.buttons["Kinds of game"]
        guard kinds.waitForExistence(timeout: 25) else {
            throw XCTSkip("no status column on this simulator: the grid keeps its strip across the top")
        }
        // The buttons stand in the column: clear of the grid, between the screen's edge and it.
        let back = app.buttons["Back to the games played last"]
        XCTAssertTrue(back.exists, "the way back is not in the column")
        print("PYTHIA-UITEST app \(app.frame), kinds button \(kinds.frame), back button \(back.frame)")
        XCTAssertEqual(kinds.frame.midX, back.frame.midX, accuracy: 1, "the column's two buttons are not in line")
        XCTAssertGreaterThanOrEqual(kinds.frame.width, 44, "the kinds button is smaller than a finger wants")

        // All Games first, whatever was on show.
        kinds.tap()
        XCTAssertTrue(choice("All Games", in: app).waitForExistence(timeout: 5), "the kinds button opened no list")
        choice("All Games", in: app).tap()
        XCTAssertTrue(head("All Games", in: app).waitForExistence(timeout: 5), "the grid's head does not say All Games")

        // Another kind: the head says so.
        kinds.tap()
        XCTAssertTrue(choice("Favorites", in: app).waitForExistence(timeout: 5), "the list has no Favorites")
        choice("Favorites", in: app).tap()
        XCTAssertTrue(head("Favorites", in: app).waitForExistence(timeout: 5), "choosing Favorites did not change the grid's head")

        // And back as it was.
        kinds.tap()
        XCTAssertTrue(choice("All Games", in: app).waitForExistence(timeout: 5))
        choice("All Games", in: app).tap()
        XCTAssertTrue(head("All Games", in: app).waitForExistence(timeout: 5))

        // The way back to the row: its last tile is the one that leads here.
        back.tap()
        let allGamesTile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "All games,")).firstMatch
        XCTAssertTrue(allGamesTile.waitForExistence(timeout: 5), "the way back did not bring the row")
        XCTAssertFalse(kinds.exists, "the column's buttons stayed over the row")
    }
}
