import XCTest

final class JournalFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func openToday() throws {
        app.open(try XCTUnwrap(URL(string: "dayfold://today")))
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 8))
    }

    private func reveal(_ element: XCUIElement, in surface: XCUIElement) {
        if element.isHittable { return }
        let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        for towardBottom in [true, false] {
            for _ in 0..<6 {
                if element.isHittable { return }
                if towardBottom { low.press(forDuration: 0.05, thenDragTo: high) }
                else { high.press(forDuration: 0.05, thenDragTo: low) }
            }
        }
        XCTAssertTrue(element.isHittable, "스크롤 후에도 조작할 수 없습니다. \(element)")
    }

    private func enter(_ text: String, in field: XCUIElement) {
        if !field.isHittable { reveal(field, in: app.collectionViews.firstMatch) }
        field.tap()
        field.typeText(text)
        let dismissKeyboard = app.buttons["journalDismissKeyboard"]
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
        dismissKeyboard.tap()
    }

    private var archiveList: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "journalArchiveList").firstMatch
    }

    private var catalog: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "recordCatalogList").firstMatch
    }

    private func openCatalog() {
        let button = app.buttons["journalLibrary-all"]
        let overview = app.scrollViews["dayOverviewPane"]
        if !button.isHittable {
            let surface = overview.buttons["journalLibrary-all"].exists ? overview : app.scrollViews["agendaPane"]
            reveal(button, in: surface)
        }
        button.tap()
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
    }

    private func selectLibrary(_ kind: String) {
        let row = catalog.buttons["recordIndex-" + kind]
        reveal(row, in: catalog)
        row.tap()
    }

    private func closeLibrary(_ title: String) {
        let bar = app.navigationBars[title]
        bar.buttons["닫기"].tap()
        waitForRemoval(bar)
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
    }

    private func closeCatalog() {
        let close = app.buttons["recordCatalogClose"]
        if !close.isHittable { catalog.swipeDown() }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        waitForRemoval(catalog)
    }

    private func openArchive() {
        openCatalog()
        selectLibrary("all")
        XCTAssertTrue(archiveList.waitForExistence(timeout: 5))
        XCTAssertTrue(archiveList.buttons["journalFilter-all"].exists)
    }

    private func selectArchiveFilter(_ kind: String) {
        let filter = archiveList.buttons["journalFilter-" + kind]
        filter.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in filter.isSelected }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, "필터 선택 실패: \(kind)")
    }

    private func waitForRemoval(_ element: XCUIElement) {
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 8), .completed)
    }

    private func deleteOpenJournalEntry() {
        let delete = app.buttons["journalDelete"]
        reveal(delete, in: app.collectionViews.firstMatch)
        delete.tap()
        app.buttons["삭제"].tap()
        waitForRemoval(app.buttons["journalSave"])
    }

    func testExpenseCreatedFromPlusPersistsAndFiltersInArchive() throws {
        let subject = "FareQA" + UUID().uuidString.prefix(8)
        let note = "Return train ticket"
        try beginJournal("expense", menuTitle: "지출 기록")
        enter(subject, in: app.textFields["journalSubject"])
        let amount = app.textFields["journalAmount"]
        enter("8724", in: amount)
        let noteField = app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch
        let options = app.buttons["expenseDetailsToggle"]
        XCTAssertFalse(noteField.exists)
        reveal(options, in: app.collectionViews.firstMatch)
        options.tap()
        enter(note, in: noteField)
        reveal(options, in: app.collectionViews.firstMatch)
        options.tap()
        waitForRemoval(noteField)
        let save = app.buttons["journalSave"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitForRemoval(save)

        app.terminate()
        try openToday()
        openArchive()
        let row = journalRow(containing: subject, in: archiveList)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let rowID = row.identifier
        XCTAssertTrue(row.label.contains("지출"))
        selectArchiveFilter("reading")
        waitForRemoval(row)
        selectArchiveFilter("expense")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.identifier, rowID)
        row.tap()

        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual((amount.value as? String)?.filter(\.isNumber), "8724")
        XCTAssertEqual(app.textFields["journalSubject"].value as? String, subject)
        reveal(noteField, in: app.collectionViews.firstMatch)
        XCTAssertEqual(noteField.value as? String, note)
        deleteOpenJournalEntry()
        XCTAssertTrue(archiveList.waitForExistence(timeout: 5))
        XCTAssertFalse(archiveList.buttons[rowID].exists)

        app.terminate()
        try openToday()
        openArchive()
        XCTAssertFalse(archiveList.buttons[rowID].exists)
    }

    func testJournalMemoLinkedFromEventAppearsInItsDetailsAfterRelaunch() throws {
        let marker = String(UUID().uuidString.prefix(8))
        let title = "EventQA" + marker
        let note = "JournalQA" + marker
        app.open(try XCTUnwrap(URL(string: "dayfold://add")))
        let titleField = app.textFields["eventTitle"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        titleField.tap()
        titleField.typeText(title)
        app.buttons["saveEvent"].tap()
        waitForRemoval(titleField)
        let eventRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                        "agendaEvent-", title)).firstMatch
        reveal(eventRow, in: app.scrollViews["agendaPane"])
        let id = String(eventRow.identifier.dropFirst("agendaEvent-".count))
        let eventURL = try XCTUnwrap(URL(string: "dayfold://event?id=" + id))
        eventRow.tap()
        // Scrolling to Delete can recycle the row containing the title field.
        let form = app.collectionViews.firstMatch
        let add = app.buttons["eventAddJournal"]
        reveal(add, in: form)
        add.tap()
        selectJournalKind("memo")
        enter(note, in: app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch)
        let save = app.buttons["journalSave"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitForRemoval(save)

        app.terminate()
        app.open(eventURL)
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        XCTAssertEqual(titleField.value as? String, title)
        let linked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                      "eventJournal-", note)).firstMatch
        reveal(linked, in: form)
        linked.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        deleteOpenJournalEntry()

        app.open(eventURL)
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        XCTAssertEqual(titleField.value as? String, title)
        reveal(add, in: form)
        XCTAssertFalse(linked.exists)
        let deleteEvent = app.buttons["deleteEvent"]
        reveal(deleteEvent, in: form)
        deleteEvent.tap()
        app.buttons["삭제"].tap()
        waitForRemoval(titleField)
    }

    private func selectJournalKind(_ kind: String) {
        let button = app.buttons["journalKind-" + kind]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func beginJournal(_ kind: String, menuTitle: String) throws {
        try openToday()
        let add = app.buttons["agenda_add"]
        reveal(add, in: app.scrollViews["agendaPane"])
        add.tap()
        let records = app.buttons["addJournal"]
        XCTAssertTrue(records.waitForExistence(timeout: 5))
        records.tap()
        // The system submenu can expose the label without the SwiftUI identifier.
        let create = app.buttons[menuTitle]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(app.buttons["journalSave"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["journalKind-" + kind].exists)
    }

    private func saveJournal() {
        let save = app.buttons["journalSave"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitForRemoval(save)
    }

    private func journalRow(containing text: String, in surface: XCUIElement) -> XCUIElement {
        surface.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                             "journalEntry-", text)).firstMatch
    }

    private func openLibrary(_ kind: String) {
        openCatalog()
        selectLibrary(kind)
        XCTAssertTrue(archiveList.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["archiveAdd-" + kind].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["journalFilter-all"].exists)
    }

    func testDedicatedReadingLibraryCreatesRestoresAndSeparatesRecords() throws {
        let book = "ShelfQA" + UUID().uuidString.prefix(8)
        try openToday()
        openLibrary("reading")
        app.buttons["archiveAdd-reading"].tap()
        let title = app.textFields["journalSubject"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["독서 기록 작성"].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let hideKeyboard = app.buttons["journalDismissKeyboard"]
        XCTAssertFalse(hideKeyboard.exists)
        XCTAssertTrue(app.textFields["journalPage"].exists)
        XCTAssertFalse(app.buttons["journalKind-interview"].exists)
        let initialScreen = XCTAttachment(screenshot: app.screenshot())
        initialScreen.name = "reading-entry-before-typing"
        initialScreen.lifetime = .keepAlways
        add(initialScreen)
        title.tap()
        XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 5))
        title.typeText(book)
        hideKeyboard.tap()
        saveJournal()

        let row = journalRow(containing: book, in: archiveList)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = row.identifier
        closeLibrary("독서 기록")
        selectLibrary("interview")
        XCTAssertTrue(archiveList.waitForExistence(timeout: 5))
        XCTAssertFalse(archiveList.buttons[id].exists)
        app.buttons["archiveAdd-interview"].tap()
        let interviewDetail = app.descendants(matching: .any).matching(identifier: "journalDetail").firstMatch
        XCTAssertTrue(interviewDetail.waitForExistence(timeout: 5))
        app.buttons["취소"].tap()
        XCTAssertTrue(app.buttons["archiveAdd-interview"].waitForExistence(timeout: 5))

        app.terminate()
        try openToday()
        openLibrary("reading")
        XCTAssertTrue(archiveList.buttons[id].waitForExistence(timeout: 5))
        archiveList.buttons[id].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, book)
        deleteOpenJournalEntry()
        XCTAssertTrue(app.buttons["archiveAdd-reading"].waitForExistence(timeout: 5))
        XCTAssertFalse(archiveList.buttons[id].exists)
    }

    func testWidgetTodayDuringArchiveDraftPreservesTextAndReturnsAfterSaving() throws {
        let memo = "WidgetDraftQA" + UUID().uuidString.prefix(8)
        try openToday()
        openLibrary("memo")
        app.buttons["archiveAdd-memo"].tap()
        let note = app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        enter(memo, in: note)

        // Use the OS route so the running app receives the link without a test-driven relaunch.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "dayfold://today")))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "열기"])).firstMatch
        if open.waitForExistence(timeout: 2) { open.tap() }
        XCTAssertTrue(app.navigationBars["메모 작성"].waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, memo)
        saveJournal()
        waitForRemoval(archiveList)
        waitForRemoval(catalog)
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 8))

        app.terminate()
        try openToday()
        openLibrary("memo")
        let row = journalRow(containing: memo, in: archiveList)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, memo)
        deleteOpenJournalEntry()
    }

    func testLibraryShortcutsAvailableFromWeeklyCalendar() throws {
        try openToday()
        let mode = app.descendants(matching: .any).matching(identifier: "agenda_mode").firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        let tabs = app.segmentedControls["agenda_mode"]
        if tabs.exists {
            tabs.buttons["주간"].tap()
        } else {
            // Large text keeps the views in a menu.
            mode.tap()
            let weekly = app.buttons["agendaMode-week"]
            XCTAssertTrue(weekly.waitForExistence(timeout: 5))
            weekly.tap()
        }
        let libraryEntrances = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "journalLibrary-"))
        XCTAssertEqual(libraryEntrances.count, 1)
        openCatalog()
        let list = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        list.name = "dayfold-record-index"
        list.lifetime = .keepAlways
        add(list)

        for (kind, title) in [("workout", "운동 기록"), ("activity", "루틴·활동 체크"), ("lessons", "레슨 이용권")] {
            selectLibrary(kind)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            closeLibrary(title)
        }
        selectLibrary("payments")
        XCTAssertTrue(app.navigationBars["전체 결제 내역"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["expenseInboxImport"].exists)
        closeLibrary("전체 결제 내역")
        for (kind, title) in [("interview", "면접 기록"), ("expense", "월별 지출 분석"), ("reading", "독서 기록"),
                              ("memo", "메모"), ("all", "전체 생활 기록")] {
            selectLibrary(kind)
            XCTAssertTrue(archiveList.waitForExistence(timeout: 5))
            XCTAssertEqual(archiveList.buttons["journalFilter-all"].exists, kind == "all")
            if kind != "all" { XCTAssertTrue(app.buttons["archiveAdd-" + kind].exists) }
            closeLibrary(title)
        }
        closeCatalog()
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        if tabs.exists {
            XCTAssertTrue(tabs.buttons["주간"].isSelected)
        } else {
            XCTAssertEqual(mode.value as? String, "주간")
        }
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "dayfold-record-navigation-week"
        home.lifetime = .keepAlways
        add(home)
    }

    func testSelectingTheSameBookKeepsAnEnteredPageDespiteOuterSpaces() throws {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        let title = app.textFields["journalSubject"]
        let page = app.textFields["journalPage"]
        try beginJournal("reading", menuTitle: "독서 기록")
        enter("The Long Way Home", in: title)
        enter("24", in: page)
        saveJournal()

        try beginJournal("reading", menuTitle: "독서 기록")
        enter(" The Long Way Home ", in: title)
        enter("87", in: page)
        XCTAssertEqual(title.value as? String, " The Long Way Home ")
        XCTAssertEqual(page.value as? String, "87")
        let recent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                      "journalSuggestion-", "The Long Way Home")).firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.tap()
        XCTAssertEqual(page.value as? String, "87")
        XCTAssertTrue(app.staticTexts["지난 기록은 24쪽이에요."].exists)
        saveJournal()

        app.terminate()
        try openToday()
        openLibrary("reading")
        let resumed = journalRow(containing: "87쪽", in: archiveList)
        XCTAssertTrue(resumed.waitForExistence(timeout: 5))
        resumed.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "The Long Way Home")
        XCTAssertEqual(page.value as? String, "87")
    }

    func testSwitchingToADifferentBookDoesNotCarryThePageOver() throws {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        let title = app.textFields["journalSubject"]
        let page = app.textFields["journalPage"]
        try beginJournal("reading", menuTitle: "독서 기록")
        enter("Harbor Lights", in: title)
        enter("45", in: page)
        saveJournal()

        try beginJournal("reading", menuTitle: "독서 기록")
        enter("Shoreline Walks", in: title)
        enter("77", in: page)
        let recent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                      "journalSuggestion-", "Harbor Lights")).firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        XCTAssertEqual(page.value as? String, "77")
        recent.tap()
        XCTAssertEqual(title.value as? String, "Harbor Lights")
        XCTAssertFalse((page.value as? String ?? "").contains(where: \.isNumber))
        XCTAssertTrue(app.staticTexts["지난 기록은 45쪽이에요."].exists)
    }

    func testRecentBookShowsPreviousPageWithoutSavingItInNewEntry() throws {
        let marker = String(UUID().uuidString.prefix(8))
        let book = "BookQA" + marker
        let followUp = "FollowQA" + marker
        let subject = app.textFields["journalSubject"]
        let page = app.textFields["journalPage"]
        let note = app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch

        try beginJournal("reading", menuTitle: "독서 기록")
        enter(book, in: subject)
        enter("137", in: page)
        saveJournal()
        app.terminate()
        try beginJournal("reading", menuTitle: "독서 기록")
        let recentBook = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                          "journalSuggestion-", book)).firstMatch
        XCTAssertTrue(recentBook.waitForExistence(timeout: 5))
        recentBook.tap()
        XCTAssertEqual(subject.value as? String, book)
        XCTAssertTrue(app.staticTexts["지난 기록은 137쪽이에요."].exists)
        XCTAssertFalse((page.value as? String ?? "").contains(where: \.isNumber))
        XCTAssertFalse(app.buttons["journalDismissKeyboard"].exists)
        enter(followUp, in: note)
        saveJournal()

        app.terminate()
        try openToday()
        openArchive()
        let second = journalRow(containing: followUp, in: archiveList)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(second.label.contains(book))
        XCTAssertFalse(second.label.contains("137쪽"))
        second.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertFalse((page.value as? String ?? "").contains(where: \.isNumber))
        deleteOpenJournalEntry()

        app.terminate()
        try openToday()
        openArchive()
        let original = journalRow(containing: book, in: archiveList)
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(original.label.contains("137쪽"))
        original.tap()
        XCTAssertEqual(page.value as? String, "137")
        deleteOpenJournalEntry()
    }

    func testInterviewCanBeFoundByCompanyAndQuestionInHomeSearch() throws {
        let marker = String(UUID().uuidString.prefix(8))
        let company = "CompanyQA" + marker
        let question = "QuestionQA" + marker
        let note = app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch
        try beginJournal("interview", menuTitle: "면접 기록")
        enter(company, in: app.textFields["journalSubject"])
        enter(question, in: note)
        saveJournal()

        app.terminate()
        try openToday()
        var entryID: String?
        for query in [company, question] {
            let search = app.buttons["openSearch"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            let field = app.textFields["searchField"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(query + "ZZ")
            XCTAssertTrue(app.staticTexts["검색 결과가 없어요"].waitForExistence(timeout: 5))
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
            let searchResults = app.descendants(matching: .any).matching(identifier: "journalSearchList").firstMatch
            XCTAssertTrue(searchResults.waitForExistence(timeout: 5))
            let result = journalRow(containing: company, in: searchResults)
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            XCTAssertTrue(result.label.contains(question))
            if let entryID {
                XCTAssertEqual(result.identifier, entryID)
                result.tap()
            } else {
                entryID = result.identifier
                app.buttons["닫기"].tap()
                waitForRemoval(field)
            }
        }
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, question)
        deleteOpenJournalEntry()
    }

    func testJournalConfirmationsKeepTheDraftAndNameWhatWillBeDeleted() throws {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        let text = "Evening walk"
        let note = app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch
        let alert = app.alerts.firstMatch
        try beginJournal("memo", menuTitle: "메모")
        enter(text, in: note)
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["변경 사항 버리기"].exists)
        alert.buttons["계속 작성"].tap()
        waitForRemoval(alert)
        XCTAssertEqual(note.value as? String, text)
        saveJournal()

        openArchive()
        let row = journalRow(containing: text, in: archiveList)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let delete = app.buttons["journalDelete"]
        XCTAssertTrue(app.buttons["journalSave"].waitForExistence(timeout: 5))
        reveal(delete, in: app.collectionViews.firstMatch)
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists)
        alert.buttons["취소"].tap()
        waitForRemoval(alert)
        deleteOpenJournalEntry()
        waitForRemoval(row)
    }
}
