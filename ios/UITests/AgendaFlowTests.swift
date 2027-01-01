import XCTest

final class AgendaFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func open(_ route: String) throws {
        let url = try XCTUnwrap(URL(string: "dayfold://" + route))
        app.open(url)
    }

    private func awaitRemoval(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed)
    }

    private func attachScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func setSwitch(_ element: XCUIElement, expected: String) {
        // SwiftUI exposes the entire settings row as a switch. Tap its control.
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }

    private enum FormDirection { case towardTop, towardBottom }

    private func scrollToEditorControl(_ element: XCUIElement, _ direction: FormDirection = .towardBottom) {
        let form = app.collectionViews.containing(.textField, identifier: "eventTitle").firstMatch
        for _ in 0..<5 {
            if element.isHittable { return }
            let surface: XCUIElement = form.exists ? form : app
            switch direction {
            case .towardTop: surface.swipeDown()
            case .towardBottom: surface.swipeUp()
            }
        }
    }

    private func revealAgendaControl(_ element: XCUIElement, first direction: FormDirection = .towardBottom,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let surface = app.scrollViews["agendaPane"]
        XCTAssertTrue(surface.waitForExistence(timeout: 8), file: file, line: line)
        let other: FormDirection = direction == .towardTop ? .towardBottom : .towardTop
        for pass in [direction, other] {
            for _ in 0..<6 {
                if element.exists && element.isHittable { return }
                let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3))
                let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.75))
                switch pass {
                case .towardBottom: low.press(forDuration: 0.05, thenDragTo: high)
                case .towardTop: high.press(forDuration: 0.05, thenDragTo: low)
                }
            }
        }
        XCTAssertTrue(element.exists && element.isHittable,
                      "일간 목록을 스크롤한 뒤에도 대상을 찾지 못했습니다. \(element)", file: file, line: line)
    }

    private func verifyHomeActions() {
        let agenda = app.scrollViews["agendaPane"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        let overview = app.scrollViews["dayOverviewPane"]
        let search = app.buttons["openSearch"]
        let settings = app.buttons["openSettings"]
        let add = app.buttons["agenda_add"]
        let more = agenda.buttons["agendaMore"]
        // A full-screen window can report portrait bounds while the Duo display is landscape.
        let captureSize = XCUIScreen.main.screenshot().image.size
        let longEdge = max(app.frame.width, app.frame.height)
        let displayWidth = captureSize.width * longEdge / max(captureSize.width, captureSize.height)
        let contentEdge = agenda.buttons["agendaFilter"]
        XCTAssertTrue(contentEdge.exists)
        let contentMaxX = contentEdge.frame.maxX
        let hasTrailingColumn = displayWidth - contentMaxX >= 44 && !agenda.buttons["agenda_add"].exists
        if hasTrailingColumn || settings.exists {
            XCTAssertTrue(add.isHittable && search.isHittable && settings.isHittable)
            XCTAssertFalse(agenda.buttons["agenda_add"].exists)
            XCTAssertFalse(more.exists)
            XCTAssertFalse(agenda.buttons["openSearch"].exists)
            XCTAssertGreaterThanOrEqual(search.frame.minX, contentMaxX, "검색 \(search.frame), 일정표 조작부 \(contentEdge.frame)")
            let trailing = displayWidth - settings.frame.midX
            XCTAssertTrue((0...64).contains(trailing), "화면 폭 \(displayWidth), 설정 \(settings.frame)")
            XCTAssertEqual(add.frame.midX, search.frame.midX, accuracy: 2)
            XCTAssertEqual(search.frame.midX, settings.frame.midX, accuracy: 2)
            XCTAssertLessThanOrEqual(add.frame.maxY, search.frame.minY + 1)
            XCTAssertLessThanOrEqual(search.frame.maxY, settings.frame.minY + 1)
            // The rail is centered beside the entire home pane, including the fixed calendar selector.
            let header = app.buttons["roleCalendarPicker"]
            XCTAssertTrue(header.exists)
            let homeMidY = (header.frame.minY + agenda.frame.maxY) / 2
            XCTAssertEqual((add.frame.midY + settings.frame.midY) / 2, homeMidY, accuracy: 20)
        } else {
            revealAgendaControl(agenda.buttons["openSearch"], first: .towardTop)
            XCTAssertTrue(more.isHittable)
            XCTAssertTrue(agenda.buttons["agenda_add"].exists)
        }
        if overview.exists || contentMaxX < displayWidth * 0.65 {
            XCTAssertTrue(overview.exists)
            XCTAssertEqual(overview.staticTexts["dayOverviewTitle"].label, "하루 기록")
            XCTAssertGreaterThan(overview.frame.midX, agenda.frame.maxX)
            if captureSize.width > captureSize.height {
                XCTAssertEqual(agenda.frame.maxX, displayWidth / 2, accuracy: 2)
                XCTAssertEqual(overview.frame.minX, displayWidth / 2, accuracy: 2)
            }
        } else {
            XCTAssertFalse(overview.exists)
            XCTAssertTrue(agenda.staticTexts["하루 시간 배분"].exists)
        }
        XCTAssertEqual(app.buttons.matching(identifier: "openSearch").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "agenda_add").count, 1)
    }

    private func openAddAction(_ identifier: String) {
        let add = app.buttons["agenda_add"]
        revealAgendaControl(add)
        add.tap()
        XCTAssertTrue(app.buttons["planEvent"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["logRecent"].exists)
        app.buttons[identifier].tap()
    }

    func testQuickAddSearchEditRestoreAndDelete() throws {
        let title = "DayfoldQA" + String(UUID().uuidString.prefix(8))
        try open("add")
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["saveEvent"].isEnabled)
        field.tap()
        field.typeText(title)
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)

        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "agendaEvent-", title)).firstMatch
        revealAgendaControl(row)
        let itemID = String(row.identifier.dropFirst("agendaEvent-".count))
        XCTAssertFalse(itemID.isEmpty)
        attachScreen("01-created-agenda")

        let overview = app.scrollViews["dayOverviewPane"]
        if overview.exists {
            row.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertFalse(overview.exists)
            let agenda = app.scrollViews["agendaPane"]
            XCTAssertTrue(agenda.exists)
            XCTAssertGreaterThanOrEqual(field.frame.minX, agenda.frame.maxX - 2)
            app.buttons["취소"].tap()
            awaitRemoval(field)
            XCTAssertTrue(overview.waitForExistence(timeout: 5))
        }

        verifyHomeActions()
        app.buttons["openSearch"].tap()
        let search = app.textFields["searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(title)
        let result = app.collectionViews.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT (identifier BEGINSWITH %@)", title, "agendaEvent-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, title)
        field.tap()
        field.typeText("Edited")
        let edited = try XCTUnwrap(field.value as? String)
        XCTAssertNotEqual(edited, title)
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)

        app.terminate()
        try open("event?id=" + itemID)
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, edited)
        attachScreen("02-restored-event-link")

        let delete = app.buttons["deleteEvent"]
        scrollToEditorControl(delete)
        delete.tap()
        app.buttons["삭제"].tap()
        awaitRemoval(field)
        app.terminate()
        try open("today")
        XCTAssertTrue(app.buttons["openSearch"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["agendaEvent-" + itemID].exists)
        try open("event?id=" + itemID)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(field.exists)
        attachScreen("03-deleted-link")
    }

    func testLockTitlePreferenceSurvivesRelaunch() throws {
        func openSettingsFromHome() throws {
            try open("today")
            verifyHomeActions()
            XCTAssertFalse(app.navigationBars.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["Dayfold"].exists)
            let settings = app.buttons["openSettings"]
            if !settings.exists {
                app.buttons["agendaMore"].tap()
                XCTAssertTrue(settings.waitForExistence(timeout: 5))
            }
            settings.tap()
        }
        try openSettingsFromHome()
        let toggle = app.switches["hideLockTitles"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let original = try XCTUnwrap(toggle.value as? String)
        let updated = original == "1" ? "0" : "1"
        setSwitch(toggle, expected: updated)

        app.terminate()
        try openSettingsFromHome()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, updated)
        setSwitch(toggle, expected: original)
        attachScreen("04-widget-privacy-settings")

        app.buttons["아이폰 캘린더 연결"].tap()
        XCTAssertTrue(app.navigationBars["연결할 캘린더"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Google 캘린더 연결 방법"].exists)
        attachScreen("05-calendar-access-state")
    }

    func testRecentRecordFromYesterdayAppearsTodayAndSurvivesRelaunch() throws {
        let title = "RecentQA" + UUID().uuidString.prefix(8)
        let note = "Prepared meeting notes"
        try open("today")
        let previous = app.buttons["이전 날"]
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        previous.tap()
        XCTAssertTrue(app.staticTexts["선택한 날의 일정"].exists)
        openAddAction("logRecent")

        let quickTitle = app.textFields["quickTitle"]
        XCTAssertTrue(quickTitle.waitForExistence(timeout: 5))
        quickTitle.tap()
        quickTitle.typeText(title)
        app.buttons["quickDismissKeyboard"].tap()
        app.buttons["quickCategory"].tap()
        app.buttons["회사 일"].tap()
        app.buttons["quickMinutes15"].tap()
        XCTAssertEqual(app.textFields["quickMinutes"].value as? String, "15")
        let quickNote = app.descendants(matching: .any).matching(identifier: "quickNote").firstMatch
        if !quickNote.isHittable {
            app.collectionViews.containing(.button, identifier: "quickCategory").firstMatch.swipeUp()
        }
        quickNote.tap()
        quickNote.typeText(note)
        app.buttons["quickSave"].tap()
        awaitRemoval(quickTitle)

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "agendaEvent-", title))
        let row = rows.firstMatch
        revealAgendaControl(row)
        XCTAssertTrue(app.staticTexts["오늘의 일정"].exists)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(row.label.contains("회사 일"))
        let itemID = row.identifier
        let savedLabel = row.label
        let range = try XCTUnwrap(savedLabel.components(separatedBy: ", ").first { $0.contains(" – ") })
        let clocks = range.components(separatedBy: " – ").map { $0.components(separatedBy: ":").compactMap(Int.init) }
        guard clocks.map(\.count) == [2, 2] else { return XCTFail("날짜 행의 시각 범위: \(savedLabel)") }
        let startMinutes = clocks[0][0] * 60 + clocks[0][1]
        let endMinutes = clocks[1][0] * 60 + clocks[1][1]
        // A record made in the first 15 minutes after midnight is clipped to this day in the agenda.
        XCTAssertEqual(endMinutes - startMinutes, min(15, endMinutes))

        app.terminate()
        try open("today")
        revealAgendaControl(row)
        XCTAssertEqual(row.identifier, itemID)
        XCTAssertEqual(row.label, savedLabel)
        row.tap()
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, title)
        let memo = app.descendants(matching: .any).matching(identifier: "eventNotes").firstMatch
        scrollToEditorControl(memo)
        XCTAssertEqual(memo.value as? String, note)
        let delete = app.buttons["deleteEvent"]
        scrollToEditorControl(delete)
        delete.tap()
        app.buttons["삭제"].tap()
        awaitRemoval(field)
        XCTAssertFalse(row.exists)
    }

    private var workoutArchive: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "workoutArchiveList").firstMatch
    }

    private func openWorkoutArchive() {
        let catalog = app.buttons["journalLibrary-all"]
        revealAgendaControl(catalog, first: .towardTop)
        catalog.tap()
        let workout = app.buttons["recordIndex-workout"]
        XCTAssertTrue(workout.waitForExistence(timeout: 5))
        workout.tap()
        XCTAssertTrue(workoutArchive.waitForExistence(timeout: 5))
    }

    private func closeWorkoutArchive() {
        app.navigationBars["운동 기록"].buttons["닫기"].tap()
        awaitRemoval(workoutArchive)
        let close = app.buttons["recordCatalogClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        awaitRemoval(close)
    }

    @MainActor
    func testWorkoutHistoryKeepsRecordedMinutesWhenCalendarFilterHidesExercise() throws {
        let title = "WalkQA" + UUID().uuidString.prefix(8)
        try open("today")
        openWorkoutArchive()
        let addWorkout = app.buttons["workoutArchiveAdd"]
        XCTAssertTrue(addWorkout.waitForExistence(timeout: 5))
        addWorkout.tap()
        let quickTitle = app.textFields["quickTitle"]
        XCTAssertTrue(quickTitle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        quickTitle.tap()
        quickTitle.typeText(title)
        app.buttons["quickDismissKeyboard"].tap()
        app.buttons["quickMinutes15"].tap()
        app.buttons["quickSave"].tap()

        XCTAssertTrue(workoutArchive.waitForExistence(timeout: 8))
        let prefix = "workoutArchiveRow-"
        let row = workoutArchive.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                      prefix, title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = String(row.identifier.dropFirst(prefix.count))
        addTeardownBlock {
            self.app.terminate()
            try self.open("event?id=" + id)
            let titleField = self.app.textFields["eventTitle"]
            guard titleField.waitForExistence(timeout: 8), titleField.value as? String == title else { return }
            let delete = self.app.buttons["deleteEvent"]
            self.scrollToEditorControl(delete)
            delete.tap()
            self.app.buttons["삭제"].tap()
            self.awaitRemoval(titleField)
        }
        XCTAssertTrue(row.label.contains("실제 15분"))
        attachScreen("dayfold-workout-history")
        row.tap()
        XCTAssertTrue(app.navigationBars["운동 편집"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["workoutActualMinutes"].value as? String, "15")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["취소"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let scope = app.segmentedControls["workoutArchiveScope"]
        scope.buttons["계획"].tap()
        awaitRemoval(row)
        scope.buttons["기록"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        closeWorkoutArchive()

        let agendaRow = app.buttons["agendaEvent-" + id]
        revealAgendaControl(agendaRow)
        let filter = app.buttons["agendaFilter"]
        revealAgendaControl(filter, first: .towardTop)
        filter.tap()
        let exercise = app.buttons["agendaFilter-exercise"]
        let work = app.buttons["agendaFilter-work"]
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        XCTAssertTrue(exercise.isSelected && work.isSelected)
        exercise.tap()
        work.tap()
        XCTAssertFalse(exercise.isSelected)
        XCTAssertFalse(work.isSelected)
        attachScreen("dayfold-calendar-filter")
        let done = app.buttons["agendaFilterDone"]
        done.tap()
        awaitRemoval(done)
        XCTAssertEqual(filter.value as? String, "5개 중 3개 표시")
        XCTAssertFalse(agendaRow.exists)
        openWorkoutArchive()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        closeWorkoutArchive()

        revealAgendaControl(filter)
        filter.tap()
        app.buttons["agendaFilterReset"].tap()
        XCTAssertTrue(exercise.isSelected && work.isSelected)
        done.tap()
        awaitRemoval(done)
        XCTAssertEqual(filter.value as? String, "전체 표시")
        revealAgendaControl(agendaRow)

        revealAgendaControl(filter, first: .towardTop)
        filter.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "dayfold://today")))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "열기"])).firstMatch
        if openButton.waitForExistence(timeout: 2) { openButton.tap() }
        awaitRemoval(done)
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 5))
    }

    func testRecentWorkoutUpdatesPlannedWorkoutWithoutDuplicatingIt() throws {
        let title = "LinkedQA" + UUID().uuidString.prefix(8)
        try open("today")
        openAddAction("planEvent")
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(title)
        app.buttons["eventCategory"].tap()
        app.buttons["운동"].tap()
        let goal = app.textFields["workoutGoalMinutes"]
        goal.tap()
        goal.typeText("30")
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "agendaEvent-", title))
        let row = rows.firstMatch
        revealAgendaControl(row)
        let id = String(row.identifier.dropFirst("agendaEvent-".count))
        XCTAssertFalse(id.isEmpty)

        openAddAction("logRecent")
        let category = app.buttons["quickCategory"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        app.buttons["운동"].tap()
        app.buttons["quickWorkout"].tap()
        app.buttons["quickWorkout-" + id].tap()
        app.buttons["quickMinutes15"].tap()
        app.buttons["quickSave"].tap()
        awaitRemoval(category)

        app.terminate()
        try open("today")
        revealAgendaControl(row)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(row.identifier, "agendaEvent-" + id)
        row.tap()
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        XCTAssertEqual(goal.value as? String, "30")
        XCTAssertEqual(app.textFields["workoutActualMinutes"].value as? String, "15")
        let delete = app.buttons["deleteEvent"]
        scrollToEditorControl(delete)
        delete.tap()
        app.buttons["삭제"].tap()
        awaitRemoval(field)
    }

    func testWorkoutGoalAndActualMinutesSurviveRelaunch() throws {
        let title = "RunQA" + String(UUID().uuidString.prefix(8))
        try open("add")
        let titleField = app.textFields["eventTitle"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 10))
        titleField.tap()
        titleField.typeText(title)

        let category = app.buttons["eventCategory"]
        category.tap()
        app.buttons["운동"].tap()
        let goal = app.textFields["workoutGoalMinutes"]
        let actual = app.textFields["workoutActualMinutes"]
        let save = app.buttons["saveEvent"]
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        goal.tap()
        goal.typeText("0")
        XCTAssertFalse(save.isEnabled)
        goal.typeText(XCUIKeyboardKey.delete.rawValue + "30")
        actual.tap()
        actual.typeText("35")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        awaitRemoval(titleField)

        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "agendaEvent-", title
        )).firstMatch
        revealAgendaControl(row)
        let itemID = String(row.identifier.dropFirst("agendaEvent-".count))
        app.terminate()
        try open("event?id=" + itemID)
        XCTAssertTrue(goal.waitForExistence(timeout: 8))
        XCTAssertEqual(goal.value as? String, "30")
        XCTAssertEqual(actual.value as? String, "35")
        let progress = app.descendants(matching: .any).matching(identifier: "workoutProgress").firstMatch
        XCTAssertTrue(progress.label.contains("목표 달성"))
        attachScreen("06-workout-goal-and-actual")

        let delete = app.buttons["deleteEvent"]
        scrollToEditorControl(delete)
        delete.tap()
        app.buttons["삭제"].tap()
        awaitRemoval(titleField)
    }

    func testPartialWorkoutStickerReopensItsNoteAndCanBeChangedToRest() throws {
        let title = "StickerQA" + UUID().uuidString.prefix(8)
        let note = "Stopped at the river"
        try open("today")
        // Yesterday's 09:00 workout is eligible at any hour, without changing the system clock.
        let previousDay = app.buttons["이전 날"]
        XCTAssertTrue(previousDay.waitForExistence(timeout: 8))
        previousDay.tap()
        openAddAction("planEvent")
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(title)
        app.buttons["eventCategory"].tap()
        app.buttons["운동"].tap()
        let goal = app.textFields["workoutGoalMinutes"]
        let actual = app.textFields["workoutActualMinutes"]
        goal.tap()
        goal.typeText("30")
        actual.tap()
        actual.typeText("12")
        app.buttons["dismissEditorKeyboard"].tap()
        let memo = app.descendants(matching: .any).matching(identifier: "eventNotes").firstMatch
        scrollToEditorControl(memo)
        memo.tap()
        memo.typeText(note)
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)

        let partial = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@ AND label CONTAINS %@",
            "workoutCheckIn-", "-partial", title
        )).firstMatch
        revealAgendaControl(partial)
        let eventID = String(partial.identifier.dropFirst("workoutCheckIn-".count).dropLast("-partial".count))
        XCTAssertFalse(eventID.isEmpty)
        let recorded = app.buttons["workoutArchiveRow-" + eventID]
        openWorkoutArchive()
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertFalse(recorded.label.contains("조금 했어요"))
        closeWorkoutArchive()
        revealAgendaControl(partial)
        partial.tap()
        openWorkoutArchive()
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertTrue(recorded.label.contains("조금 했어요"))

        app.terminate()
        try open("today")
        XCTAssertTrue(previousDay.waitForExistence(timeout: 8))
        previousDay.tap()
        openWorkoutArchive()
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        recorded.tap()
        scrollToEditorControl(memo)
        XCTAssertTrue(memo.isHittable)
        XCTAssertEqual(memo.value as? String, note)
        scrollToEditorControl(field, .towardTop)
        XCTAssertEqual(field.value as? String, title)
        scrollToEditorControl(goal)
        XCTAssertEqual(goal.value as? String, "30")
        scrollToEditorControl(actual)
        XCTAssertEqual(actual.value as? String, "12")
        let change = app.buttons["editWorkoutCheckIn"]
        scrollToEditorControl(change)
        change.tap()
        app.buttons["editCheckIn-rest"].tap()
        scrollToEditorControl(memo)
        XCTAssertEqual(memo.value as? String, note)
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertTrue(recorded.label.contains("오늘은 쉬었어요"))
        closeWorkoutArchive()

        try open("event?id=" + eventID)
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(actual.value as? String, "12")
        let delete = app.buttons["deleteEvent"]
        scrollToEditorControl(delete)
        delete.tap()
        app.buttons["삭제"].tap()
        awaitRemoval(field)
        openWorkoutArchive()
        XCTAssertFalse(recorded.exists)
    }

    func testEventConfirmationsKeepTheDraftAndNameWhatWillBeDeleted() {
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launch()
        let title = "Planning"
        let field = app.textFields["eventTitle"]
        let alert = app.alerts.firstMatch
        openAddAction("planEvent")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(title)
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["변경 사항 버리기"].exists)
        alert.buttons["계속 작성"].tap()
        awaitRemoval(alert)
        XCTAssertEqual(field.value as? String, title)
        app.buttons["saveEvent"].tap()
        awaitRemoval(field)

        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "agendaEvent-", title)).firstMatch
        revealAgendaControl(row)
        row.tap()
        let delete = app.buttons["deleteEvent"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        scrollToEditorControl(delete)
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists)
        alert.buttons["취소"].tap()
        awaitRemoval(alert)
        XCTAssertTrue(delete.exists)
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["삭제"].tap()
        awaitRemoval(app.buttons["saveEvent"])
        awaitRemoval(row)
    }
}
