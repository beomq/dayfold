import XCTest

final class RoutineFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var agenda: XCUIElement { app.scrollViews["agendaPane"] }
    private var overview: XCUIElement {
        let pane = app.scrollViews["dayOverviewPane"]
        return pane.exists ? pane : agenda
    }
    private var routineForm: XCUIElement { app.collectionViews.firstMatch }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func openToday() throws {
        app.open(try XCTUnwrap(URL(string: "dayfold://today")))
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
    }

    private func reveal(_ element: XCUIElement, in surface: XCUIElement, towardTop: Bool = false) {
        for up in [!towardTop, towardTop] {
            for _ in 0..<7 {
                if element.isHittable { return }
                let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3))
                let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7))
                if up { low.press(forDuration: 0.05, thenDragTo: high) }
                else { high.press(forDuration: 0.05, thenDragTo: low) }
            }
        }
        XCTAssertTrue(element.isHittable, "스크롤 뒤에도 조작할 수 없습니다. \(element)")
    }

    private func waitForRemoval(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed)
    }

    private func startRoutine(_ title: String) throws {
        try openToday()
        let add = app.buttons["agenda_add"]
        reveal(add, in: agenda)
        add.tap()
        let create = app.buttons["addRoutine"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        let name = app.textFields["routineTitle"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(title)
        app.buttons["routineDismissKeyboard"].tap()
        waitForRemoval(app.keyboards.firstMatch)
    }

    private func enable(_ toggle: XCUIElement) {
        reveal(toggle, in: routineForm)
        guard toggle.value as? String != "1" else { return }
        let nestedSwitch = toggle.switches.firstMatch
        let control = nestedSwitch.exists ? nestedSwitch : toggle
        if control.frame.width > control.frame.height * 3 {
            // SwiftUI sometimes exposes the whole form row as a switch.
            let trailing = control.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            trailing.withOffset(CGVector(dx: -control.frame.height, dy: 0)).tap()
        } else {
            // Tap the exposed track, not the thumb of the off switch.
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed,
                       "스위치 \(toggle.identifier), 조작 영역 \(control.frame), 현재 값 \(String(describing: toggle.value))")
    }

    private func saveRoutine() {
        let save = app.buttons["routineSave"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitForRemoval(save)
    }

    private func openManager() {
        let manage = app.buttons["routineManage"]
        reveal(manage, in: overview)
        manage.tap()
        XCTAssertTrue(app.buttons["routineManagerAdd"].waitForExistence(timeout: 5))
    }

    private func archiveRoutine(_ id: String) {
        openManager()
        let item = app.buttons["routineManageEntry-" + id]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertTrue(app.buttons["routineSave"].waitForExistence(timeout: 5))
        let archive = app.buttons["routineArchive"]
        reveal(archive, in: routineForm)
        archive.tap()
        app.buttons["종료"].tap()
        waitForRemoval(app.buttons["routineSave"])
    }

    func testDailyReadingCheckInPersistsOneJournalEntry() throws {
        let marker = String(UUID().uuidString.prefix(8))
        let title = "RoutineQA" + marker
        let book = "BookQA" + marker
        let note = "ChapterQA" + marker
        try startRoutine(title)
        let daily = app.buttons["routineEveryDay"]
        reveal(daily, in: routineForm)
        daily.tap()
        enable(app.switches["routineReading"])
        let bookField = app.textFields["routineBook"]
        reveal(bookField, in: routineForm)
        bookField.tap()
        bookField.typeText(book)
        app.buttons["routineDismissKeyboard"].tap()
        saveRoutine()

        let check = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                     "routineCheck-", title)).firstMatch
        reveal(check, in: agenda)
        let id = String(check.identifier.dropFirst("routineCheck-".count))
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(check.value as? String, "미완료")
        check.tap()
        let page = app.textFields["routineReadingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        page.tap()
        page.typeText("31")
        let dismissKeyboard = app.buttons["routineReadingDismissKeyboard"]
        if dismissKeyboard.isHittable { dismissKeyboard.tap() }
        let sentence = app.descendants(matching: .any).matching(identifier: "routineReadingNote").firstMatch
        reveal(sentence, in: app.collectionViews.containing(.textField, identifier: "routineReadingPage").firstMatch)
        sentence.tap()
        sentence.typeText(note)
        let save = app.buttons["routineReadingSave"]
        save.tap()
        waitForRemoval(save)

        app.terminate()
        try openToday()
        reveal(check, in: agenda)
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(check.identifier, "routineCheck-" + id)
        XCTAssertEqual(check.value as? String, "완료")
        XCTAssertTrue(check.isEnabled)
        let noSlot = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "routineSlot-" + id))
        XCTAssertEqual(noSlot.count, 0)
        archiveRoutine(id)

        app.terminate()
        try openToday()
        let catalog = app.buttons["journalLibrary-all"]
        reveal(catalog, in: agenda, towardTop: true)
        catalog.tap()
        let reading = app.buttons["recordIndex-reading"]
        let catalogList = app.descendants(matching: .any).matching(identifier: "recordCatalogList").firstMatch
        XCTAssertTrue(catalogList.waitForExistence(timeout: 5))
        reveal(reading, in: catalogList)
        reading.tap()
        let list = app.descendants(matching: .any).matching(identifier: "journalArchiveList").firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let records = list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                        "journalEntry-", book))
        let record = records.firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(record.label.contains("31쪽"))
        XCTAssertTrue(record.label.contains(note))
        record.tap()
        let delete = app.buttons["journalDelete"]
        reveal(delete, in: app.collectionViews.firstMatch)
        delete.tap()
        app.buttons["삭제"].tap()
        waitForRemoval(app.buttons["journalSave"])
    }

    func testOpeningAWidgetKeepsAnUnsavedReadingNote() throws {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        try startRoutine("Reading")
        enable(app.switches["routineReading"])
        saveRoutine()
        let check = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "routineCheck-")).firstMatch
        reveal(check, in: agenda)
        check.tap()
        let page = app.textFields["routineReadingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        page.tap()
        page.typeText("31")

        // The medium widget opens this address.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "dayfold://add")))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "열기"])).firstMatch
        if openButton.waitForExistence(timeout: 2) { openButton.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertFalse(app.textFields["eventTitle"].waitForExistence(timeout: 3))
        XCTAssertEqual(page.value as? String, "31")

        // What the widget asked for follows once the note is saved.
        app.buttons["routineReadingSave"].tap()
        XCTAssertTrue(app.textFields["eventTitle"].waitForExistence(timeout: 5))
    }

    func testTimedWeekdayRoutineSkipsSaturdayAndCanBeArchivedThere() throws {
        let title = "WeekQA" + UUID().uuidString.prefix(8)
        try startRoutine(title)
        let workdays = app.buttons["routineWorkdays"]
        reveal(workdays, in: routineForm)
        workdays.tap()
        for weekday in 1...7 {
            XCTAssertEqual(app.buttons["routineWeekday-\(weekday)"].isSelected, (2...6).contains(weekday))
        }
        enable(app.switches["routineTimed"])
        XCTAssertTrue(app.datePickers["routineTime"].exists)
        saveRoutine()

        try openToday()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let today = calendar.startOfDay(for: Date())
        let untilFriday = (6 - calendar.component(.weekday, from: today) + 7) % 7
        let friday = try XCTUnwrap(calendar.date(byAdding: .day, value: untilFriday, to: today))
        let next = agenda.buttons["다음 날"]
        reveal(next, in: agenda, towardTop: true)
        for _ in 0..<untilFriday { next.tap() }
        let fridayLabel = "\(calendar.component(.month, from: friday))월 \(calendar.component(.day, from: friday))일 금요일"
        let fridayDate = agenda.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", fridayLabel)).firstMatch
        XCTAssertTrue(fridayDate.isSelected)
        let checks = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                         "routineCheck-", title))
        let fridayCheck = checks.firstMatch
        reveal(fridayCheck, in: agenda)
        let id = String(fridayCheck.identifier.dropFirst("routineCheck-".count))
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(checks.count, 1)
        XCTAssertTrue(fridayCheck.label.contains("09:00"))
        XCTAssertEqual(fridayCheck.value as? String, untilFriday == 0 ? "미완료" : "예정")

        reveal(next, in: agenda, towardTop: true)
        next.tap()
        waitForRemoval(fridayCheck)
        reveal(app.buttons["routineManage"], in: overview)
        XCTAssertEqual(checks.count, 0)
        XCTAssertFalse(app.buttons["routineCheck-" + id].exists)
        archiveRoutine(id)
        app.terminate()
        try openToday()
        openManager()
        XCTAssertFalse(app.buttons["routineManageEntry-" + id].exists)
    }

    func testRoutineConfirmationsKeepTheDraftAndTheRoutine() throws {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        let title = "Stretching"
        let alert = app.alerts.firstMatch
        try startRoutine(title)
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["변경 사항 버리기"].exists)
        alert.buttons["계속 작성"].tap()
        waitForRemoval(alert)
        XCTAssertEqual(app.textFields["routineTitle"].value as? String, title)
        saveRoutine()

        openManager()
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "routineManageEntry-")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let archive = app.buttons["routineArchive"]
        XCTAssertTrue(app.buttons["routineSave"].waitForExistence(timeout: 5))
        reveal(archive, in: routineForm)
        archive.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["종료"].exists)
        alert.buttons["취소"].tap()
        waitForRemoval(alert)
        XCTAssertTrue(archive.exists)
        archive.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["종료"].tap()
        waitForRemoval(app.buttons["routineSave"])
    }
}
