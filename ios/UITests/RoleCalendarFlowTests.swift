import XCTest
import UIKit

final class RoleCalendarFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 8))
    }

    private func choose(_ role: String) {
        let picker = app.buttons["roleCalendarPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let option = app.buttons["roleCalendar-" + role]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
    }

    private func reveal(_ control: XCUIElement, in surface: XCUIElement, towardTop: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(surface.waitForExistence(timeout: 5), file: file, line: line)
        for up in [towardTop, !towardTop] {
            for _ in 0..<6 {
                if control.exists && control.isHittable { return }
                let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.27))
                let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.73))
                if up { high.press(forDuration: 0.05, thenDragTo: low) }
                else { low.press(forDuration: 0.05, thenDragTo: high) }
            }
        }
        XCTAssertTrue(control.isHittable, "스크롤 뒤에도 조작할 수 없어요. \(control)", file: file, line: line)
    }

    private func expect(_ control: XCUIElement, _ predicate: NSPredicate,
                        file: StaticString = #filePath, line: UInt = #line) {
        let changed = XCTNSPredicateExpectation(predicate: predicate, object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed, file: file, line: line)
    }

    private func capture(_ name: String, element: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: element?.screenshot() ?? XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The views sit side by side as tabs. Large text keeps them in a menu.
    private var agendaModeControl: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "agenda_mode").firstMatch
    }

    private func shownAgendaMode() -> String? {
        let tabs = app.segmentedControls["agenda_mode"]
        if tabs.exists {
            return tabs.buttons.matching(NSPredicate(format: "selected == true")).firstMatch.label
        }
        return app.buttons["agenda_mode"].value as? String
    }

    private func expectAgendaMode(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.shownAgendaMode() == title },
                                              object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 6), .completed, file: file, line: line)
    }

    private func showAgenda(_ key: String, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let tabs = app.segmentedControls["agenda_mode"]
        if tabs.exists {
            tabs.buttons[title].tap()
        } else {
            app.buttons["agenda_mode"].tap()
            let option = app.buttons["agendaMode-" + key]
            XCTAssertTrue(option.waitForExistence(timeout: 5), file: file, line: line)
            option.tap()
        }
        expectAgendaMode(title, file: file, line: line)
    }

    private func selectYesterday() -> String {
        let agenda = app.scrollViews["agendaPane"]
        agenda.buttons["이전 날"].tap()
        let selected = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND selected == true",
                                                           "agendaDay-")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        return String(selected.identifier.dropFirst("agendaDay-".count))
    }

    private func fill(_ field: XCUIElement, text: String, dismiss: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
        app.buttons[dismiss].tap()
    }

    func testEditingActualMinutesAfterRestCountsUntilRestIsChosenAgain() throws {
        let agenda = app.scrollViews["agendaPane"]
        _ = selectYesterday()
        let add = agenda.buttons["agenda_add"]
        reveal(add, in: agenda)
        add.tap()
        app.buttons["planEvent"].tap()
        let title = app.textFields["eventTitle"]
        fill(title, text: "Park run", dismiss: "dismissEditorKeyboard")
        app.buttons["eventCategory"].tap()
        app.buttons["운동"].tap()
        app.buttons["saveEvent"].tap()
        expect(title, NSPredicate(format: "exists == false"))

        let rest = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                                                       "workoutCheckIn-", "-rest")).firstMatch
        reveal(rest, in: agenda)
        let id = String(rest.identifier.dropFirst("workoutCheckIn-".count).dropLast("-rest".count))
        let row = agenda.buttons["agendaEvent-" + id]
        rest.tap()
        expect(rest, NSPredicate(format: "exists == false"))
        row.tap()
        let minutes = app.textFields["workoutActualMinutes"]
        let form = app.collectionViews.firstMatch
        reveal(minutes, in: form)
        fill(minutes, text: "15", dismiss: "dismissEditorKeyboard")
        XCTAssertEqual(minutes.value as? String, "15")
        capture("edited-actual")
        app.buttons["saveEvent"].tap()
        expect(minutes, NSPredicate(format: "exists == false"))

        choose("workout")
        let workout = app.scrollViews["roleWorkoutCalendar"]
        let duration = workout.descendants(matching: .any).matching(identifier: "workoutWeekTime").firstMatch
        reveal(duration, in: workout, towardTop: true)
        capture("edited-week")
        XCTAssertEqual(duration.value as? String, "15분")
        choose("all")
        reveal(rest, in: agenda)
        rest.tap()
        expect(rest, NSPredicate(format: "exists == false"))
        app.terminate()
        app.launch()
        _ = selectYesterday()
        choose("workout")
        let rested = workout.buttons["workoutCalendarRow-" + id]
        reveal(rested, in: workout)
        XCTAssertTrue(rested.label.contains("휴식"))
        XCTAssertTrue(rested.label.contains("15분"))
        XCTAssertEqual(duration.value as? String, "0분")
        choose("all")
        reveal(row, in: agenda)
        row.tap()
        reveal(minutes, in: form)
        XCTAssertEqual(minutes.value as? String, "15")
        let sticker = app.buttons["editWorkoutCheckIn"]
        reveal(sticker, in: form)
        sticker.tap()
        XCTAssertTrue(app.buttons["editCheckIn-rest"].exists)
    }

    func testRecordLibraryAndSearchHaveSeparateTouchTargets() {
        let library = app.buttons["journalLibrary-all"]
        let search = app.buttons["openSearch"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertFalse(library.frame.intersects(search.frame))
    }

    func testPersonalExpenseCanBeSavedWithOnlyAnAmount() {
        choose("expense")
        app.buttons["roleAdd"].tap()
        let amount = app.textFields["journalAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.textViews["journalNote"].exists)
        capture("expense-quick-input")
        fill(amount, text: "4500", dismiss: "journalDismissKeyboard")
        app.buttons["journalSave"].tap()
        expect(amount, NSPredicate(format: "exists == false"))

        let calendar = app.scrollViews["roleExpenseCalendar"]
        let row = calendar.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "journalEntry-")).firstMatch
        reveal(row, in: calendar)
        let fields = row.label.components(separatedBy: ", ")
        XCTAssertEqual(fields.filter { $0 == "지출" }.count, 1)
        XCTAssertEqual(fields.filter { $0.contains("4,500원") }, ["내 지출 4,500원"])
    }

    func testSixWeekExpenseGridKeepsDateAlignedWithCompactAmount() throws {
        choose("expense")
        let picker = app.buttons["roleCalendarPicker"]
        expect(picker, NSPredicate(format: "value == %@", "지출 캘린더"))
        picker.tap()
        for (role, title) in [("all", "전체"), ("workout", "운동"), ("activity", "활동"),
                              ("reading", "독서"), ("expense", "지출")] {
            let option = app.buttons["roleCalendar-" + role]
            XCTAssertTrue(option.exists)
            XCTAssertEqual(option.label, title)
        }
        capture("calendar-role-menu")
        app.buttons["roleCalendar-expense"].tap()

        let surface = app.scrollViews["roleExpenseCalendar"]
        let calendar = Calendar(identifier: .gregorian)
        var first = try XCTUnwrap(calendar.dateInterval(of: .month, for: Date())).start
        // A Sunday-first month occupies six rows when its leading blanks plus its days exceed 35.
        while let days = calendar.range(of: .day, in: .month, for: first),
              calendar.component(.weekday, from: first) - 1 + days.count <= 35 {
            first = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: first))
            surface.buttons["roleMonthPrevious"].tap()
        }
        let dates = surface.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "roleDay-"))
        let day = dates.matching(NSPredicate(format: "identifier ENDSWITH %@", "-08")).firstMatch
        let eighth = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: first))
        let neighborSuffix = calendar.component(.weekday, from: eighth) == 7 ? "-07" : "-09"
        let neighbor = dates.matching(NSPredicate(format: "identifier ENDSWITH %@", neighborSuffix)).firstMatch
        day.tap()
        expect(day, NSPredicate(format: "selected == true"))
        let emptySize = day.frame.size
        XCTAssertGreaterThanOrEqual(emptySize.height + 1, emptySize.width)
        let twoLines = UIFont.preferredFont(forTextStyle: .subheadline).lineHeight
            + UIFont.preferredFont(forTextStyle: .caption1).lineHeight
        if twoLines + 8 <= emptySize.width {
            XCTAssertEqual(emptySize.height, emptySize.width, accuracy: 1)
        }
        XCTAssertEqual(emptySize.height, neighbor.frame.height, accuracy: 1)
        capture("square-day-before", element: day)

        app.buttons["roleAdd"].tap()
        let amount = app.textFields["journalAmount"]
        fill(amount, text: "21210000", dismiss: "journalDismissKeyboard")
        app.buttons["journalSave"].tap()
        expect(amount, NSPredicate(format: "exists == false"))
        reveal(day, in: surface, towardTop: true)
        XCTAssertTrue(day.isSelected)
        XCTAssertEqual(day.frame.height, emptySize.height, accuracy: 1)
        XCTAssertEqual(day.frame.width, emptySize.width, accuracy: 1)
        XCTAssertEqual(day.frame.midY, neighbor.frame.midY, accuracy: 1)
        XCTAssertEqual(day.value as? String, "결제 1건, 내 지출 21,210,000원")
        capture("square-day-with-2121man", element: day)
        capture("six-week-expense-2121man")
        let row = surface.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "journalEntry-")).firstMatch
        reveal(row, in: surface)
        row.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "21,210,000")
    }

    func testTwoBillionWonKeepsTheDayAndOpensTheExactAmount() {
        choose("expense")
        let calendar = app.scrollViews["roleExpenseCalendar"]
        let day = calendar.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND selected == true",
                                                         "roleDay-")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        let id = day.identifier
        capture("date-before-payment", element: day)
        app.buttons["roleAdd"].tap()
        let amount = app.textFields["journalAmount"]
        fill(amount, text: "2000000000", dismiss: "journalDismissKeyboard")
        XCTAssertEqual(amount.value as? String, "2,000,000,000")
        app.buttons["journalSave"].tap()
        expect(amount, NSPredicate(format: "exists == false"))

        let selected = calendar.buttons[id]
        reveal(selected, in: calendar, towardTop: true)
        XCTAssertTrue(selected.isSelected)
        XCTAssertEqual(selected.value as? String, "결제 1건, 내 지출 2,000,000,000원")
        capture("date-with-two-billion", element: selected)
        capture("diary-two-billion")

        let row = calendar.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                         "journalEntry-", "내 지출 2,000,000,000원")).firstMatch
        reveal(row, in: calendar)
        row.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "2,000,000,000")
    }

    func testExpenseCalendarSavesPersonalShareOnSelectedDayAcrossRoles() {
        let key = selectYesterday()
        choose("expense")
        let expenses = app.scrollViews["roleExpenseCalendar"]
        let expenseDay = expenses.buttons["roleDay-" + key]
        expect(expenseDay, NSPredicate(format: "selected == true"))
        let add = expenses.buttons["expenseCalendarAdd"]
        reveal(add, in: expenses)
        add.tap()
        let subject = app.textFields["journalSubject"]
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "journalNote").firstMatch.exists)
        fill(subject, text: "Lunch", dismiss: "journalDismissKeyboard")
        fill(app.textFields["journalAmount"], text: "12000", dismiss: "journalDismissKeyboard")
        let split = app.buttons["expenseSplitMode"]
        let form = app.collectionViews.containing(.textField, identifier: "journalAmount").firstMatch
        reveal(split, in: form)
        split.tap()
        app.buttons["절반 정산"].tap()
        app.buttons["journalSave"].tap()
        expect(subject, NSPredicate(format: "exists == false"))

        let total = expenses.descendants(matching: .any).matching(identifier: "expenseCalendarDayPersonal").firstMatch
        let row = expenses.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                         "journalEntry-", "Lunch")).firstMatch
        reveal(row, in: expenses)
        XCTAssertFalse(total.exists, "거래 한 건인 날에는 일 합계가 중복되지 않아야 합니다.")
        let id = row.identifier
        XCTAssertTrue(row.label.hasPrefix("Lunch, 내 지출 6,000원"))
        XCTAssertFalse(row.label.contains("총 결제"))
        XCTAssertFalse(row.label.contains("받을 돈"))
        capture("expense-calendar-selected-day")
        row.tap()
        let amount = app.textFields["journalAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual((amount.value as? String)?.filter(\.isNumber), "12000")
        let outstanding = app.descendants(matching: .any).matching(identifier: "expenseOutstanding").firstMatch
        reveal(outstanding, in: form)
        XCTAssertEqual((outstanding.value as? String)?.filter(\.isNumber), "6000")
        app.navigationBars.buttons["취소"].tap()
        expect(amount, NSPredicate(format: "exists == false"))

        reveal(add, in: expenses)
        add.tap()
        fill(amount, text: "4500", dismiss: "journalDismissKeyboard")
        app.buttons["journalSave"].tap()
        expect(amount, NSPredicate(format: "exists == false"))
        reveal(total, in: expenses)
        XCTAssertEqual(total.label.filter(\.isNumber), "10500")

        choose("activity")
        let activities = app.scrollViews["roleActivityCalendar"]
        expect(activities.buttons["roleDay-" + key], NSPredicate(format: "selected == true"))
        choose("all")
        let agenda = app.scrollViews["agendaPane"]
        expect(agenda.buttons["agendaDay-" + key], NSPredicate(format: "selected == true"))
        reveal(agenda.buttons[id], in: agenda)
    }

    func testActivityWeekAndMonthKeepSelectionAcrossMonthBoundary() throws {
        let wide = app.scrollViews["dayOverviewPane"].exists
        choose("activity")
        let surface = app.scrollViews["roleActivityCalendar"]
        let dates = surface.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "roleDay-"))
        let toggle = surface.buttons["activityCalendarPeriodToggle"]
        if wide {
            XCTAssertGreaterThanOrEqual(dates.count, 28)
            XCTAssertFalse(toggle.exists)
            return
        }
        XCTAssertEqual(dates.count, 7)
        XCTAssertEqual(toggle.value as? String, "주간")
        let original = dates.matching(NSPredicate(format: "selected == true")).firstMatch.identifier
        toggle.tap()
        expect(toggle, NSPredicate(format: "value == %@", "월간"))
        XCTAssertGreaterThanOrEqual(dates.count, 28)
        XCTAssertTrue(surface.buttons[original].isSelected)

        // Pick the first of this month so moving back a week must enter the previous month.
        let first = dates.matching(NSPredicate(format: "identifier ENDSWITH %@", "-01")).firstMatch
        let firstID = first.identifier
        first.tap()
        toggle.tap()
        expect(toggle, NSPredicate(format: "value == %@", "주간"))
        XCTAssertEqual(dates.count, 7)
        XCTAssertTrue(surface.buttons[firstID].isSelected)
        surface.buttons["roleWeekPrevious"].tap()
        let selected = dates.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertNotEqual(selected.identifier.dropLast(2), firstID.dropLast(2))
        surface.buttons["roleWeekNext"].tap()
        XCTAssertTrue(surface.buttons[firstID].isSelected)
        surface.buttons["roleMonthToday"].tap()
        XCTAssertTrue(surface.buttons[original].isSelected)
    }

    func testActivityCalendarChecksAndUndoesUntimedActivityForSelectedDay() {
        let key = selectYesterday()
        choose("activity")
        let calendar = app.scrollViews["roleActivityCalendar"]
        expect(calendar.buttons["roleDay-" + key], NSPredicate(format: "selected == true"))
        let add = calendar.buttons["activityCalendarAdd"]
        reveal(add, in: calendar)
        add.tap()
        let title = app.textFields["routineTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["routineOnDemand"].isSelected)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        fill(title, text: "Study", dismiss: "routineDismissKeyboard")
        app.buttons["routineSave"].tap()
        expect(title, NSPredicate(format: "exists == false"))

        let check = calendar.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                          "activityCheck-", "Study")).firstMatch
        reveal(check, in: calendar)
        check.tap()
        expect(check, NSPredicate(format: "value == %@", "완료"))
        capture("activity-calendar-selected-day")
        choose("expense")
        choose("activity")
        reveal(check, in: calendar)
        expect(check, NSPredicate(format: "value == %@", "완료"))
        check.tap()
        expect(check, NSPredicate(format: "value == %@", "미완료"))
        choose("all")
        expect(app.scrollViews["agendaPane"].buttons["agendaDay-" + key], NSPredicate(format: "selected == true"))
    }

    func testAddingFutureActivityWithFilterShowsItAndKeepsRecordLibraryReachable() {
        let agenda = app.scrollViews["agendaPane"]
        let wide = app.scrollViews["dayOverviewPane"].exists
        // Leave a full day of margin if midnight passes while filling the three forms.
        agenda.buttons["다음 날"].tap()
        agenda.buttons["다음 날"].tap()
        choose("activity")
        let calendar = app.scrollViews["roleActivityCalendar"]
        let add = calendar.buttons["activityCalendarAdd"]
        let filter = calendar.buttons["activityCalendarFilter"]
        func register(_ name: String, first: Bool = false) {
            if wide || first {
                reveal(add, in: calendar)
                add.tap()
            } else {
                XCTAssertFalse(add.exists)
                app.buttons["roleAdd"].tap()
            }
            let field = app.textFields["routineTitle"]
            fill(field, text: name, dismiss: "routineDismissKeyboard")
            app.buttons["routineSave"].tap()
            expect(field, NSPredicate(format: "exists == false"))
        }
        register("Study", first: true)
        register("Tennis")
        reveal(filter, in: calendar)
        filter.tap()
        let option = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH %@)",
                                                       "Study", "activityCheck-")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        expect(filter, NSPredicate(format: "value == %@", "Study"))

        register("Cycling")
        expect(filter, NSPredicate(format: "value == %@", "모든 활동"))
        let future = calendar.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                           "activityCheck-", "Cycling")).firstMatch
        XCTAssertTrue(future.waitForExistence(timeout: 5))
        XCTAssertFalse(future.isEnabled)
        if wide {
            let month = calendar.descendants(matching: .any).matching(identifier: "roleMonthTitle").firstMatch
            XCTAssertLessThan(month.frame.maxX, add.frame.minX)
            XCTAssertLessThan(abs(month.frame.midY - add.frame.midY), 60)
        }
        let library = app.buttons["openRecordLibraries"]
        if !library.isHittable { app.buttons["더보기"].tap() }
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let catalog = app.descendants(matching: .any).matching(identifier: "recordCatalogList").firstMatch
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        XCTAssertTrue(catalog.buttons["recordIndex-activity"].exists)
        app.buttons["recordCatalogClose"].tap()
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
    }

    func testAgendaModesKeepTheSelectedDayAndCalendarPosition() throws {
        choose("reading")
        let check = app.buttons["readingQuickCheck"]
        reveal(check, in: app.scrollViews["roleReadingCalendar"])
        check.tap()
        expect(check, NSPredicate(format: "value == %@", "읽음"))
        choose("all")

        let agenda = app.scrollViews["agendaPane"]
        let mode = agendaModeControl
        let role = app.buttons["roleCalendarPicker"]
        let title = agenda.descendants(matching: .any).matching(identifier: "agendaPeriodTitle").firstMatch
        let dates = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agendaDay-"))
        let selectedDate = dates.matching(NSPredicate(format: "selected == true")).firstMatch
        let reading = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                         "journalEntry-", "독서")).firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertEqual(shownAgendaMode(), "일간")
        XCTAssertTrue(role.isHittable && mode.isHittable)
        XCTAssertTrue(selectedDate.waitForExistence(timeout: 5))
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        let todayID = selectedDate.identifier
        let periodTop = title.frame.minY
        XCTAssertLessThanOrEqual(max(role.frame.maxY, mode.frame.maxY), periodTop)
        XCTAssertEqual(dates.count, 7)
        capture("agenda-layout-day")

        showAgenda("week", "주간")
        XCTAssertEqual(dates.count, 7)
        XCTAssertEqual(selectedDate.identifier, todayID)
        XCTAssertEqual(title.frame.minY, periodTop, accuracy: 8)
        XCTAssertTrue(reading.exists)
        capture("agenda-layout-week")

        showAgenda("month", "월간")
        XCTAssertGreaterThanOrEqual(dates.count, 28)
        XCTAssertEqual(selectedDate.identifier, todayID)
        XCTAssertEqual(title.frame.minY, periodTop, accuracy: 8)
        XCTAssertTrue(reading.exists)
        capture("agenda-layout-month")

        agenda.buttons["다음 달"].tap()
        expect(selectedDate, NSPredicate(format: "identifier != %@", todayID))
        let followingMonthDay = selectedDate.identifier
        showAgenda("week", "주간")
        XCTAssertEqual(selectedDate.identifier, followingMonthDay)
        showAgenda("list", "목록")
        XCTAssertEqual(dates.count, 0)
        showAgenda("day", "일간")
        XCTAssertEqual(selectedDate.identifier, followingMonthDay)
        agenda.buttons["오늘로 이동"].tap()
        expect(selectedDate, NSPredicate(format: "identifier == %@", todayID))
        XCTAssertTrue(reading.exists)
    }

    func testKeepingDuoDraftPreservesWeekAndSelectedDate() throws {
        let agenda = app.scrollViews["agendaPane"]
        let overview = app.scrollViews["dayOverviewPane"]
        try XCTSkipUnless(overview.exists, "펼친 Duo의 두 화면에서만 실행합니다.")
        XCTAssertTrue(agendaModeControl.waitForExistence(timeout: 5))
        showAgenda("week", "주간")

        let dates = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agendaDay-"))
        let selectedID = dates.matching(NSPredicate(format: "selected == true")).firstMatch.identifier
        let otherID = dates.matching(NSPredicate(format: "selected == false")).firstMatch.identifier
        let other = agenda.buttons[otherID]
        app.buttons["agenda_add"].tap()
        let plan = app.buttons["planEvent"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        plan.tap()
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(field.frame.minX, agenda.frame.maxX - 2)
        XCTAssertEqual(shownAgendaMode(), "주간")
        let draft = "Design review"
        field.tap()
        field.typeText(draft)
        app.buttons["dismissEditorKeyboard"].tap()

        let discard = app.buttons["변경 버리고 이동"]
        let keep = app.buttons["계속 작성"]
        choose("expense")
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        expect(discard, NSPredicate(format: "exists == false"))
        XCTAssertEqual(app.buttons["roleCalendarPicker"].value as? String, "전체 캘린더")
        XCTAssertEqual(field.value as? String, draft)

        other.tap()
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        expect(discard, NSPredicate(format: "exists == false"))
        XCTAssertEqual(shownAgendaMode(), "주간")
        XCTAssertTrue(agenda.buttons[selectedID].isSelected)
        XCTAssertEqual(field.value as? String, draft)

        other.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        expectAgendaMode("일간")
        XCTAssertTrue(other.isSelected)
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists)
    }

    func testReadingDayCheckAppearsOnceInAllCalendarAndCanBeUndone() {
        choose("workout")
        XCTAssertTrue(app.scrollViews["roleWorkoutCalendar"].waitForExistence(timeout: 5))
        choose("reading")
        let reading = app.scrollViews["roleReadingCalendar"]
        let check = app.buttons["readingQuickCheck"]
        reveal(check, in: reading)
        expect(check, NSPredicate(format: "value == %@", "미기록"))
        check.tap()
        expect(check, NSPredicate(format: "value == %@", "읽음"))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("role-reading-checked")

        choose("all")
        let agenda = app.scrollViews["agendaPane"]
        let marks = agenda.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                       "journalEntry-", "독서"))
        let mark = marks.firstMatch
        reveal(mark, in: agenda)
        XCTAssertEqual(marks.count, 1)
        let recordID = mark.identifier
        mark.tap()
        reveal(check, in: reading)
        expect(check, NSPredicate(format: "value == %@", "읽음"))
        check.tap()
        expect(check, NSPredicate(format: "value == %@", "미기록"))
        choose("all")
        XCTAssertTrue(agenda.waitForExistence(timeout: 5))
        expect(agenda.buttons[recordID], NSPredicate(format: "exists == false"))
    }

    func testWorkoutWeekNamesItsDatesAndAnEmptyReviewHasNoZeroRows() throws {
        choose("workout")
        let workout = app.scrollViews["roleWorkoutCalendar"]
        let range = workout.staticTexts["workoutWeekRange"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        let week = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: Date()))
        let last = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: week.end))
        let style = Date.FormatStyle.dateTime.locale(Locale(identifier: "ko_KR")).month().day()
        for date in [week.start, last] {
            XCTAssertTrue(range.label.contains(date.formatted(style)), "일요일부터 토요일까지 표시해야 합니다. " + range.label)
        }

        app.buttons["workoutWeeklyReview"].tap()
        let report = app.descendants(matching: .any).matching(identifier: "workoutReportList").firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(report.staticTexts["workoutReportSummary"].exists)
        for row in ["workoutReportCount", "workoutReportTime", "workoutReportDays", "workoutReportStreak"] {
            XCTAssertFalse(report.descendants(matching: .any).matching(identifier: row).firstMatch.exists, row)
        }
        app.navigationBars["주간 결산"].buttons["닫기"].tap()
        expect(report, NSPredicate(format: "exists == false"))
    }

    @MainActor
    func testWorkoutMonthSummaryClearsTheSelectedDayAtLargestText() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 8))
        choose("workout")
        let calendar = app.scrollViews["roleWorkoutCalendar"]
        let summary = calendar.staticTexts["workoutMonthSummary"]
        let title = calendar.staticTexts["workoutDayTitle"]
        reveal(summary, in: calendar)
        reveal(title, in: calendar)
        XCTAssertTrue(summary.label.contains("전체 운동"))
        // The day panel starts 14 points above its heading.
        XCTAssertGreaterThan(title.frame.minY - summary.frame.maxY, 14)
    }

    @MainActor
    func testManualWorkoutUpdatesWeeklySummaryAndOpensDetail() throws {
        choose("workout")
        let workout = app.scrollViews["roleWorkoutCalendar"]
        XCTAssertTrue(workout.waitForExistence(timeout: 5))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        let today = calendar.startOfDay(for: Date())
        // Yesterday has a daytime end time even if this test runs right after midnight.
        let date = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        if !calendar.isDate(today, equalTo: date, toGranularity: .month) {
            let previous = app.buttons["roleMonthPrevious"]
            reveal(previous, in: workout)
            previous.tap()
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let key = String(format: "%04d-%02d-%02d", try XCTUnwrap(parts.year), try XCTUnwrap(parts.month),
                         try XCTUnwrap(parts.day))
        let day = app.buttons["roleDay-" + key]
        reveal(day, in: workout)
        day.tap()
        let metric = workout.descendants(matching: .any).matching(identifier: "workoutWeekCount").firstMatch
        expect(day, NSPredicate(format: "selected == true"))
        let baselineText = try XCTUnwrap(metric.value as? String)
        let baseline = try XCTUnwrap(Int(baselineText.filter(\.isNumber)))

        let title = "달리기"
        let add = app.buttons["workoutCalendarAdd"]
        reveal(add, in: workout)
        add.tap()
        let field = app.textFields["quickTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["workoutActivityPicker"].tap()
        app.buttons[title].tap()
        app.buttons["quickMinutes15"].tap()
        app.buttons["quickSave"].tap()
        expect(field, NSPredicate(format: "exists == false"))

        let prefix = "workoutCalendarRow-"
        let row = workout.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                      prefix, title)).firstMatch
        reveal(row, in: workout)
        let id = String(row.identifier.dropFirst(prefix.count))
        XCTAssertNotNil(UUID(uuidString: id))

        let expectedCount = "\(baseline + 1)회"
        expect(metric, NSPredicate(format: "value == %@", expectedCount))
        let weekTime = workout.descendants(matching: .any).matching(identifier: "workoutWeekTime").firstMatch
        let expectedDuration = try XCTUnwrap(weekTime.value as? String)
        XCTAssertTrue(row.label.contains("15분"))
        row.tap()
        let detail = app.scrollViews["workoutDetail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let duration = detail.descendants(matching: .any).matching(identifier: "workoutDetailDuration").firstMatch
        expect(duration, NSPredicate(format: "value == %@", "15분"))
        XCTAssertTrue(detail.staticTexts[title].exists)
        capture("role-workout-detail")
        app.navigationBars["운동 상세"].buttons["닫기"].tap()
        expect(detail, NSPredicate(format: "exists == false"))

        let review = app.buttons["workoutWeeklyReview"]
        reveal(review, in: workout, towardTop: true)
        capture("role-workout-week")
        review.tap()
        let report = app.descendants(matching: .any).matching(identifier: "workoutReportList").firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        // Opening from this week shows the previous full week first.
        let week = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: date))
        if (week.start..<week.end).contains(today) { app.buttons["workoutReportNext"].tap() }
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: week.end))
        let dateStyle = Date.FormatStyle.dateTime.locale(Locale(identifier: "ko_KR")).month().day()
        let range = week.start.formatted(dateStyle) + " – " + end.formatted(dateStyle)
        XCTAssertTrue(report.staticTexts[range].exists, "일요일부터 토요일까지 표시해야 합니다.")
        let count = report.descendants(matching: .any).matching(identifier: "workoutReportCount").firstMatch
        let time = report.descendants(matching: .any).matching(identifier: "workoutReportTime").firstMatch
        expect(count, NSPredicate(format: "value == %@", expectedCount))
        expect(time, NSPredicate(format: "value == %@", expectedDuration))
        capture("role-workout-weekly-report")

        app.navigationBars["주간 결산"].buttons["닫기"].tap()
        expect(report, NSPredicate(format: "exists == false"))
        choose("all")
        let agenda = app.scrollViews["agendaPane"]
        let event = agenda.buttons["agendaEvent-" + id]
        reveal(event, in: agenda)
        XCTAssertTrue(event.label.contains("08:45 – 09:00"), "선택한 날짜의 오전 9시에 끝나는 15분 운동이어야 합니다. " + event.label)
    }

    func testReadingStartsWithTheCheckAndNamesTheRecordRow() {
        choose("reading")
        let reading = app.scrollViews["roleReadingCalendar"]
        let check = app.buttons["readingQuickCheck"], add = app.buttons["readingAddDetail"]
        reveal(add, in: reading)
        XCTAssertEqual(check.frame.height, add.frame.height, accuracy: 1)
        add.tap()
        fill(app.textFields["journalSubject"], text: "Quiet book", dismiss: "journalDismissKeyboard")
        app.buttons["journalSave"].tap()
        let row = reading.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Quiet book", "독서 기록 보기")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        reveal(row, in: reading)
        row.tap()
        XCTAssertTrue(app.buttons["journalSave"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testReadingCheckStaysInPlaceAtTheLargestText() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.scrollViews["agendaPane"].waitForExistence(timeout: 8))
        choose("reading")
        let check = app.buttons["readingQuickCheck"]
        reveal(check, in: app.scrollViews["roleReadingCalendar"])
        let place = check.frame.minY
        for state in ["읽음", "미기록"] {
            check.tap()
            expect(check, NSPredicate(format: "value == %@", state))
            XCTAssertEqual(check.frame.minY, place, accuracy: 1, "표시를 바꾸자 버튼이 움직였습니다. \(state)")
        }
    }

    func testSettingsShowTheCalendarConnection() {
        if !app.buttons["openSettings"].exists {
            let more = app.buttons["agendaMore"]
            reveal(more, in: app.scrollViews["agendaPane"], towardTop: true)
            more.tap()
        }
        app.buttons["openSettings"].tap()
        let row = app.buttons["아이폰 캘린더 연결"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        expect(row, NSPredicate(format: "value != nil AND value != ''"))
    }
}
