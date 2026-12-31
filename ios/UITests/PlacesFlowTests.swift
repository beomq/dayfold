import XCTest

final class PlacesFlowTests: XCTestCase {
    private let app = XCUIApplication()

    private func openPlaces() throws {
        app.open(try XCTUnwrap(URL(string: "dayfold://today")))
        let agenda = app.scrollViews["agendaPane"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        let records = agenda.buttons["journalLibrary-all"]
        for _ in 0..<5 where !records.isHittable { agenda.swipeUp() }
        records.tap()
        let catalog = app.descendants(matching: .any).matching(identifier: "recordCatalogList").firstMatch
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        let places = catalog.buttons["recordIndex-places"]
        for _ in 0..<5 where !places.isHittable { catalog.swipeUp() }
        XCTAssertTrue(places.isHittable)
        places.tap()
        XCTAssertTrue(app.buttons["placeManualAdd"].waitForExistence(timeout: 5))
    }

    func testSavedPlaceCanBeUsedForAnAppointment() throws {
        continueAfterFailure = false
        let name = "Bookshop" + String(UUID().uuidString.prefix(6))
        try openPlaces()
        app.buttons["placeManualAdd"].tap()
        let nameField = app.textFields["manualPlaceName"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        let address = app.textFields["manualPlaceAddress"]
        address.tap()
        address.typeText("21 River Road")
        let group = app.textFields["placeGroup"]
        group.tap()
        group.typeText("Weekend")
        app.buttons["placeConfirmSave"].tap()

        let row = app.buttons["placeRow-" + name]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // Reopen from disk before choosing the saved candidate.
        app.terminate()
        try openPlaces()
        row.tap()
        app.buttons["placeChoose"].tap()
        let title = app.textFields["eventTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        let dismissKeyboard = app.buttons["dismissEditorKeyboard"]
        if dismissKeyboard.isHittable { dismissKeyboard.tap() }
        let location = app.textFields["eventLocation"]
        let form = app.collectionViews.containing(.textField, identifier: "eventTitle").firstMatch
        for _ in 0..<5 where !location.isHittable { form.swipeUp() }
        XCTAssertEqual(location.value as? String, name + " · 21 River Road")

        app.terminate()
        try openPlaces()
        row.swipeLeft()
        app.buttons["삭제"].firstMatch.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
    }

    func testDeletedPlaceCanBeRestoredFromTheSwipeAndTheVisibleButton() throws {
        continueAfterFailure = false
        let name = "Garden" + String(UUID().uuidString.prefix(6))
        try openPlaces()
        app.buttons["placeManualAdd"].tap()
        let nameField = app.textFields["manualPlaceName"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["placeConfirmSave"].tap()

        // Saving selects the new place.
        let row = app.buttons["placeRow-" + name]
        let delete = app.buttons["placeDelete"]
        let undo = app.buttons["placeUndo"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.label.contains(name))
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertFalse(delete.exists)
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(undo.exists)

        app.terminate()
        try openPlaces()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(undo.exists)
        row.swipeLeft()
        app.buttons["삭제"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(undo.exists)
        app.terminate()
        try openPlaces()
        XCTAssertFalse(row.exists)
    }
}
