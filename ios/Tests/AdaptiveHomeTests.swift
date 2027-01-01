import SwiftUI
import UIKit
import XCTest
@testable import Dayfold

final class AdaptiveHomeTests: XCTestCase {
    func testHomeReadsOnceAcrossInitialActivationAndTemporaryInterruptions() {
        var refresh = HomeRefreshState()
        let initial = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
        XCTAssertTrue(initial.readLocal)
        XCTAssertFalse(initial.refreshCalendar, "The initial month query is already attached to the view")
        for _ in 0..<10 {
            let next = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
            XCTAssertFalse(next.readLocal)
            XCTAssertFalse(next.refreshCalendar)
        }
        refresh.enterBackground()
        let returned = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
        XCTAssertTrue(returned.readLocal)
        XCTAssertTrue(returned.refreshCalendar)
    }

    func testHomeRetriesProtectedDataAndHandlesCalendarChangesWhileInactive() {
        var refresh = HomeRefreshState()
        XCTAssertFalse(refresh.activate(unlocked: false, calendarAccess: true, calendarsSelected: true).readLocal)
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true).readLocal)
        let revoked = refresh.activate(unlocked: true, calendarAccess: false, calendarsSelected: true)
        XCTAssertTrue(revoked.refreshCalendar)
        XCTAssertFalse(revoked.readLocal)
        refresh.calendarChanged = true
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true).refreshCalendar)
        refresh.enterBackground()
        XCTAssertFalse(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: false).refreshCalendar)
        refresh.localChanged = true
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: false).readLocal)
    }

    func testDismissingFailedEventReadDoesNotMakeAnEmptyDayUntilRetrySucceeds() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.json")
        let journal = directory.appendingPathComponent("journal.json")
        let damaged = Data("{".utf8)
        try damaged.write(to: events)
        var home = HomeRefreshState()
        home.reloadEvents { try DayStore.load(from: events) }
        home.reloadJournal { try JournalStore.snapshot(at: journal) }
        XCTAssertTrue(home.showsReadAlert)
        home.dismissReadAlert()

        XCTAssertFalse(home.showsReadAlert)
        XCTAssertEqual(home.failedSources, [.events])
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: []), .localFailure)
        XCTAssertEqual(home.agendaState(queryLoaded: false, loadedSelection: nil, selectedIDs: []), .localFailure)
        XCTAssertFalse(files.fileExists(atPath: journal.path))
        XCTAssertThrowsError(try DayStore.save([], to: events, replacing: home.localEvents))
        home.reloadEvents { try DayStore.load(from: events) }
        XCTAssertEqual(home.failedSources, [.events])
        XCTAssertEqual(try Data(contentsOf: events), damaged)
        home.dismissReadAlert()

        let empty = Data(#"{"version":2,"events":[]}"#.utf8)
        try empty.write(to: events)
        home.reloadEvents { try DayStore.load(from: events) }
        XCTAssertEqual(try Data(contentsOf: events), empty)
        XCTAssertTrue(home.failedSources.isEmpty)
        XCTAssertFalse(home.showsReadAlert)
        XCTAssertTrue(home.localEvents.isEmpty)
        XCTAssertEqual(home.agendaState(queryLoaded: false, loadedSelection: nil, selectedIDs: []), .loading)
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: []), .complete)

        let selected: Set<String> = ["work", "home"]
        XCTAssertEqual(home.agendaState(queryLoaded: false, loadedSelection: selected, selectedIDs: selected), .loading)
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: selected), .partial)
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: ["work"], selectedIDs: selected), .partial)
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: ["work", "old"], selectedIDs: selected), .partial)
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: selected, selectedIDs: selected), .complete)
    }

    func testFailedRefreshKeepsLastGoodRowsAndRetriesOnlyTheRepairedSource() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.json")
        let journal = directory.appendingPathComponent("journal.json")
        let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-06T14:20:00+09:00"))
        let meeting = DayEvent(id: UUID().uuidString, title: "회의", category: .work, start: day,
                               end: day.addingTimeInterval(1800), allDay: false, location: "", notes: "")
        try DayStore.save([meeting], to: events)
        var home = HomeRefreshState()
        home.reloadEvents { try DayStore.load(from: events) }
        var updated = meeting
        updated.title = "변경된 회의"
        try DayStore.save([updated], to: events, replacing: [meeting])
        let savedEvents = try Data(contentsOf: events)
        try Data("{".utf8).write(to: events)
        home.reloadEvents { try DayStore.load(from: events) }
        let memo = JournalEntry(day: day, note: "메모", createdAt: day)
        _ = try JournalStore.save(memo, replacing: nil, at: journal)
        let savedJournal = try Data(contentsOf: journal)
        home.reloadJournal { try JournalStore.snapshot(at: journal) }
        XCTAssertEqual(home.localEvents, [meeting])
        XCTAssertFalse(home.localEventsLoaded)
        XCTAssertEqual(home.journalEntries, [memo])
        XCTAssertEqual(home.failedSources, [.events])

        try Data().write(to: journal)
        home.reloadJournal { try JournalStore.snapshot(at: journal) }
        home.dismissReadAlert()
        XCTAssertEqual(home.failedSources, [.events, .journal])
        XCTAssertEqual(home.journalEntries, [memo])
        try savedEvents.write(to: events)
        home.reloadEvents { try DayStore.load(from: events) }
        XCTAssertEqual(home.localEvents, [updated])
        XCTAssertTrue(home.localEventsLoaded)
        XCTAssertEqual(home.failedSources, [.journal])
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: []), .localFailure)
        XCTAssertEqual(try Data(contentsOf: journal), Data())

        try savedJournal.write(to: journal)
        home.reloadJournal { try JournalStore.snapshot(at: journal) }
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: []), .complete)
        XCTAssertEqual(home.localEvents, [updated])
        XCTAssertEqual(home.journalEntries, [memo])
        XCTAssertEqual(try Data(contentsOf: events), savedEvents)
        XCTAssertEqual(try Data(contentsOf: journal), savedJournal)
    }

    func testReadNoticeKeepsDamageAndANewerFormatApart() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.json")
        let journal = directory.appendingPathComponent("journal.json")
        let damaged = Data("{".utf8), newerEvents = Data(#"{"version":3,"events":[]}"#.utf8)
        let newerJournal = Data(#"{"version":7,"entries":[]}"#.utf8)
        var home = HomeRefreshState()
        func read(_ eventData: Data, _ journalData: Data) throws -> HomeRefreshState.ReadNotice {
            try eventData.write(to: events)
            try journalData.write(to: journal)
            home.reloadEvents { try DayStore.load(from: events) }
            home.reloadJournal { try JournalStore.snapshot(at: journal) }
            XCTAssertEqual(try Data(contentsOf: events), eventData)
            XCTAssertEqual(try Data(contentsOf: journal), journalData)
            return try XCTUnwrap(home.readNotice())
        }
        let title = "저장한 일정과 생활 기록을 읽지 못했어요", untouched = "저장된 파일은 그대로 있어요."
        let update = "더 새로운 Dayfold에서 저장했어요. 앱을 업데이트해야 볼 수 있어요."

        XCTAssertEqual(try read(damaged, damaged), .init(title: title, details: [untouched], retries: [.events, .journal]))
        XCTAssertEqual(try read(newerEvents, newerJournal), .init(title: title, details: [update, untouched], retries: []))
        XCTAssertEqual(try read(newerEvents, damaged), .init(
            title: title, details: ["일정은 " + update, "생활 기록은 저장된 내용을 확인하지 못했어요.", untouched], retries: [.journal]))
        XCTAssertEqual(try read(damaged, newerJournal), .init(
            title: title, details: ["생활 기록은 " + update, "일정은 저장된 내용을 확인하지 못했어요.", untouched], retries: [.events]))

        // Missing device calendars stay visible next to an unread file.
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: ["work"]), .localFailure)
        XCTAssertTrue(home.missesCalendars(queryLoaded: true, loadedSelection: nil, selectedIDs: ["work"]))
        XCTAssertFalse(home.missesCalendars(queryLoaded: false, loadedSelection: nil, selectedIDs: ["work"]))
        XCTAssertFalse(home.missesCalendars(queryLoaded: true, loadedSelection: nil, selectedIDs: []))
    }

    func testReadNoticeMentionsOldRowsOnlyWhereThereAreSome() throws {
        struct Unreadable: Error {}
        let calendar = Calendar.current
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 12)))
        let today = try XCTUnwrap(calendar.dateInterval(of: .day, for: noon))
        let tomorrow = try XCTUnwrap(calendar.dateInterval(of: .day, for: today.end))
        let meeting = DayEvent(id: UUID().uuidString, title: "회의", category: .work, start: noon,
                               end: noon.addingTimeInterval(1800), allDay: false, location: "", notes: "")
        var home = HomeRefreshState()
        home.reloadEvents { [meeting] }
        XCTAssertNil(home.readNotice(showing: [.events]))
        home.reloadEvents { throw Unreadable() }

        XCTAssertTrue(home.hasEvents(in: today))
        XCTAssertFalse(home.hasEvents(in: today, hiding: [.work]))
        XCTAssertFalse(home.hasEvents(in: tomorrow))
        let untouched = "저장된 파일은 그대로 있어요."
        XCTAssertEqual(home.readNotice(showing: [.events])?.details, [untouched, "마지막으로 읽은 일정을 표시하고 있어요."])
        XCTAssertEqual(home.readNotice(showing: [.journal])?.details, [untouched], "The journal was not what failed")
        XCTAssertEqual(home.readNotice()?.details, [untouched])
    }

    func testSuccessfulSaveEndsTheReadFailure() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.json")
        try Data("{".utf8).write(to: events)
        var home = HomeRefreshState()
        home.reloadJournal { ([], RoutineState(), []) }
        home.reloadEvents { try DayStore.load(from: events) }
        XCTAssertNotNil(home.readNotice())

        try Data(#"{"version":2,"events":[]}"#.utf8).write(to: events)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let meeting = DayEvent(id: UUID().uuidString, title: "회의", category: .work, start: start,
                               end: start.addingTimeInterval(1800), allDay: false, location: "", notes: "")
        try DayStore.save([meeting], to: events, replacing: [])
        home.savedEvents([meeting])
        XCTAssertNil(home.readNotice())
        XCTAssertFalse(home.showsReadAlert)
        XCTAssertEqual(home.localEvents, [meeting])
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: []), .complete)
    }

    func testChosenCalendarsOutOfReachCanBeTakenOutOfTheSelection() {
        let selected: Set<String> = ["home", "old"]
        XCTAssertEqual(DeviceCalendars.unreachable(selected, found: ["home", "work"]), ["old"])
        XCTAssertEqual(DeviceCalendars.unreachable(selected, found: nil), selected, "Nothing can be read without access")
        XCTAssertTrue(DeviceCalendars.unreachable(["home"], found: ["home"]).isEmpty)
        XCTAssertTrue(DeviceCalendars.unreachable([], found: nil).isEmpty)

        var home = HomeRefreshState()
        home.reloadEvents { [] }
        home.reloadJournal { ([], RoutineState(), []) }
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: selected), .partial)
        let left = selected.subtracting(DeviceCalendars.unreachable(selected, found: ["home"]))
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: left, selectedIDs: left), .complete)
        let none = selected.subtracting(DeviceCalendars.unreachable(selected, found: nil))
        XCTAssertEqual(home.agendaState(queryLoaded: true, loadedSelection: nil, selectedIDs: none), .complete)
    }

    func testComingBackKeepsTheLastCalendarResultUntilTheNewOneIsThere() throws {
        let calendar = Calendar.current
        let january = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let february = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 2, day: 1)))
        let selected: Set<String> = ["work", "home"]
        let before = CalendarQuery(startOfMonth: january, revision: 0), again = CalendarQuery(startOfMonth: january, revision: 1)
        var home = HomeRefreshState()
        home.reloadEvents { [] }
        home.reloadJournal { ([], RoutineState(), []) }
        func state(_ query: CalendarQuery, after loaded: CalendarQuery?, complete: Set<String>?,
                   selectedIDs: Set<String>) -> HomeRefreshState.AgendaState {
            home.agendaState(queryLoaded: query.canShow(loaded, readFor: selected, selectedIDs: selectedIDs),
                             loadedSelection: complete, selectedIDs: selectedIDs)
        }
        XCTAssertEqual(state(before, after: nil, complete: nil, selectedIDs: selected), .loading, "The first read")
        XCTAssertEqual(state(before, after: before, complete: selected, selectedIDs: selected), .complete)
        XCTAssertEqual(state(again, after: before, complete: selected, selectedIDs: selected), .complete)
        XCTAssertEqual(state(again, after: before, complete: nil, selectedIDs: selected), .partial, "A failure is not forgotten either")
        XCTAssertEqual(state(CalendarQuery(startOfMonth: february, revision: 1), after: before, complete: selected,
                             selectedIDs: selected), .loading, "Another month")
        XCTAssertEqual(state(again, after: before, complete: selected, selectedIDs: ["work"]), .loading, "Other calendars")
    }

    func testAnEventIsOnlyGoneIfTheFileWasRead() {
        struct Unreadable: Error {}
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let run = DayEvent(id: "run", title: "달리기", category: .exercise, start: start,
                           end: start.addingTimeInterval(1800), allDay: false, location: "", notes: "")
        var home = HomeRefreshState()
        home.reloadEvents { throw Unreadable() }
        XCTAssertEqual(home.openedEvent("run"), .unread)
        XCTAssertFalse(home.knowsWorkouts, "No workout was read, which is not the same as none")
        home.reloadEvents { [run] }
        XCTAssertEqual(home.openedEvent("run"), .found(run))
        XCTAssertEqual(home.openedEvent("walk"), .gone)
        home.reloadEvents { throw Unreadable() }
        XCTAssertEqual(home.openedEvent("walk"), .unread)
        XCTAssertTrue(home.knowsWorkouts)
        home.reloadEvents { [] }
        XCTAssertEqual(home.openedEvent("run"), .gone)
        XCTAssertTrue(home.knowsWorkouts)
    }

    @MainActor
    func testFoldingKeepsActiveNoteAndInsertionPoint() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }

        let start = Date()
        let event = DayEvent(id: "adaptive-home-note", title: "책 읽기", category: .personal,
                             start: start, end: start.addingTimeInterval(1800), allDay: false,
                             location: "", notes: "책갈피")
        var hasTrailingToolbar = false
        let home = UIHostingController(rootView: AdaptiveTestHome(event: event) { hasTrailingToolbar = $0 })
        container.addChild(home)
        home.traitOverrides.horizontalSizeClass = .regular
        home.view.frame = CGRect(x: 0, y: 0, width: 850, height: 780)
        container.view.addSubview(home.view)
        home.didMove(toParent: container)

        var noteControl: (UIView & UITextInput)?
        try await waitUntil("넓은 홈의 오른쪽 편집 영역에 메모가 나타난다") {
            home.view.layoutIfNeeded()
            noteControl = self.textControl(in: home.view, showing: event.notes)
            guard let noteControl else { return false }
            return noteControl.convert(noteControl.bounds, to: home.view).midX > home.view.bounds.midX
        }
        let note = try XCTUnwrap(noteControl)
        XCTAssertTrue(note.becomeFirstResponder())
        let end = note.endOfDocument
        note.selectedTextRange = note.textRange(from: end, to: end)
        note.insertText("ABC")
        let caret = try XCTUnwrap(note.position(from: note.beginningOfDocument, offset: event.notes.utf16.count + 1))
        note.selectedTextRange = note.textRange(from: caret, to: caret)

        for sizeClass in [UIUserInterfaceSizeClass.compact, .regular] {
            let compact = sizeClass == .compact
            home.traitOverrides.horizontalSizeClass = sizeClass
            home.view.frame.size.width = compact ? 390 : 850
            home.view.setNeedsLayout()
            let direction = compact ? "접힘" : "펼침"
            var geometry = ""
            try await waitUntil("\(direction) 편집 폼 위치 오류. \(geometry)") {
                home.view.layoutIfNeeded()
                geometry = "홈 \(home.view.bounds), 메모 연결 \(note.isDescendant(of: home.view)), 포커스 \(note.isFirstResponder)"
                guard note.isDescendant(of: home.view),
                      let form = sequence(first: note as UIView, next: { $0.superview }).first(where: { $0 is UICollectionView })
                else { return false }
                let formFrame = form.convert(form.bounds, to: home.view)
                let noteFrame = note.convert(note.bounds, to: home.view)
                let expectedLeading = compact ? home.view.safeAreaLayoutGuide.layoutFrame.minX : home.view.bounds.midX
                geometry += ", 폼 \(formFrame), 메모 \(noteFrame), 예상 시작 \(expectedLeading)"
                return abs(formFrame.minX - expectedLeading) <= 2 &&
                    (formFrame.minX...formFrame.maxX).contains(noteFrame.midX)
            }
            let form = try XCTUnwrap(sequence(first: note as UIView, next: { $0.superview }).first { $0 is UICollectionView })
            let formFrame = form.convert(form.bounds, to: home.view)
            if compact && !hasTrailingToolbar {
                XCTAssertLessThan(home.view.bounds.maxX - formFrame.maxX, 44, "시스템 오른쪽 열이 없는 좁은 화면에서는 편집기가 전체 폭을 사용한다")
            } else {
                let noteFrame = note.convert(note.bounds, to: home.view)
                let lastEditableX = home.view.bounds.maxX - 44
                XCTAssertLessThanOrEqual(noteFrame.maxX, lastEditableX,
                                         "메모 \(noteFrame), 허용 오른쪽 끝 \(lastEditableX), 폼 \(formFrame), 안전 영역 \(home.view.safeAreaInsets)")
            }
            XCTAssertTrue(note.isFirstResponder)
            XCTAssertEqual(text(in: note), event.notes + "ABC")
            let selection = try XCTUnwrap(note.selectedTextRange)
            XCTAssertTrue(selection.isEmpty)
            XCTAssertEqual(note.offset(from: note.beginningOfDocument, to: selection.start), event.notes.utf16.count + 1)
        }

        note.insertText("!")
        XCTAssertEqual(text(in: note), event.notes + "A!BC")
    }

    @MainActor
    private func text(in control: UITextInput) -> String? {
        guard let range = control.textRange(from: control.beginningOfDocument, to: control.endOfDocument) else { return nil }
        return control.text(in: range)
    }

    @MainActor
    private func textControl(in view: UIView, showing value: String) -> (UIView & UITextInput)? {
        if let control = view as? (UIView & UITextInput), control.canBecomeFirstResponder, text(in: control) == value {
            return control
        }
        for child in view.subviews {
            if let control = textControl(in: child, showing: value) { return control }
        }
        return nil
    }

    @MainActor
    private func waitUntil(_ description: @autoclosure () -> String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard .now < deadline else {
                XCTFail(description())
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func testARecordFindsItsMovedEventButNeverAnotherOne() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)))
        }
        func link(_ calendarID: String, _ item: String, from start: Date, on day: Date) -> DeviceCalendars.RecordLink {
            .init(record: UUID(), eventID: DeviceCalendars.identifier(calendar: calendarID, item: item, occurrence: start), day: day)
        }
        // All of them are called "주간 회의" in their calendars. The title is never looked at.
        let noon = link("work", "meeting", from: try date(5, 12), on: try date(5, 0))
        let nightBefore = link("work", "meeting", from: try date(4, 23, 59), on: try date(5, 0))
        let otherCalendar = link("home", "meeting", from: try date(5, 12), on: try date(5, 0))
        let otherEvent = link("work", "lunch", from: try date(5, 12), on: try date(5, 0))
        let tooFar = link("work", "meeting", from: try date(7, 12), on: try date(5, 0))
        let local = DeviceCalendars.RecordLink(record: UUID(), eventID: UUID().uuidString, day: try date(5, 0))
        let all = [noon, nightBefore, otherCalendar, otherEvent, tooFar, local]
        let found = DeviceCalendars.earlierLinks(all, calendar: "work", item: "meeting", in: calendar)
        XCTAssertEqual(Set(found.map(\.record)), [noon.record, nightBefore.record])
        XCTAssertEqual(DeviceCalendars.earlierLinks(all, calendar: "home", item: "meeting", in: calendar).map(\.record), [otherCalendar.record])

        // An all-day event of Seoul, read after a flight to New York.
        let allDay = link("work", "holiday", from: try date(5, 0), on: try date(5, 0))
        var newYork = calendar
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let there = DeviceCalendars.RecordLink(record: allDay.record, eventID: allDay.eventID,
                                               day: try XCTUnwrap(newYork.date(from: DateComponents(year: 2027, month: 1, day: 5))))
        XCTAssertEqual(DeviceCalendars.earlierLinks([there], calendar: "work", item: "holiday", in: newYork).map(\.record), [allDay.record])
    }
}

private struct AdaptiveTestHome: View {
    let event: DayEvent
    let reportTrailingToolbar: (Bool) -> Void
    @Environment(\.self) private var environment

    private var hasTrailingToolbar: Bool {
        if #available(iOS 27.1, *) { return environment.toolbarVerticalEdge == .trailing }
        return false
    }

    var body: some View {
        DayfoldHome(editing: event)
            .onChange(of: hasTrailingToolbar, initial: true) { _, trailing in reportTrailingToolbar(trailing) }
    }
}
