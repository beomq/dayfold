import Foundation
import XCTest
@testable import Dayfold

final class WorkoutCheckInTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 2_000_000)

    private func event(_ id: String = "walk") -> DayEvent {
        DayEvent(id: id, title: "퇴근 후 걷기", category: .exercise, start: start, end: start.addingTimeInterval(1800),
                 allDay: false, location: "강변", notes: "다리까지", checkInReminder: true)
    }

    private func withCalendar(_ test: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try test(dir.appendingPathComponent("calendar.json"))
    }

    func testWorkoutArchiveSeparatesRecordedResultsFromUnloggedPlans() {
        var timed = event("timed")
        timed.workout = WorkoutRecord(actualMinutes: 15, healthWorkoutID: UUID().uuidString)
        var rest = event("rest")
        rest.start = start.addingTimeInterval(-86400)
        rest.end = rest.start.addingTimeInterval(1800)
        rest.checkIn = .rest
        var planned = event("planned")
        planned.start = start.addingTimeInterval(86400)
        planned.end = planned.start.addingTimeInterval(1800)
        planned.workout = WorkoutRecord(goalMinutes: 30)
        var pastPlan = event("past-plan")
        pastPlan.start = start.addingTimeInterval(-172800)
        pastPlan.end = pastPlan.start.addingTimeInterval(1800)
        var other = timed
        other.category = .personal
        var source = timed
        source.external = true
        let events = [rest, planned, timed, other, source, pastPlan]
        XCTAssertEqual(WorkoutArchiveScope.recorded.matches(in: events, query: ""), [timed, rest])
        XCTAssertEqual(WorkoutArchiveScope.plans.matches(in: events, query: ""), [planned, pastPlan])
        XCTAssertEqual(WorkoutArchiveScope.recorded.matches(in: events, query: "강변  다리까지"), [timed, rest])
        XCTAssertTrue(WorkoutArchiveScope.recorded.matches(in: events, query: "강변 수영장").isEmpty)
    }

    func testNotificationRecordsOnceEvenWhenWorkoutSnapshotIsUnreadable() throws {
        try withCalendar { url in
            var walk = event()
            walk.workout = WorkoutRecord(goalMinutes: 30, actualMinutes: 12, healthWorkoutID: UUID().uuidString)
            try DayStore.save([walk], to: url)
            let dir = url.appendingPathExtension("workouts")
            let snapshot = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
            let original = try Data(contentsOf: snapshot)
            let unreadable = Data("a locked workout snapshot".utf8)
            try unreadable.write(to: snapshot)
            XCTAssertThrowsError(try DayStore.load(from: url))

            func notify(_ value: WorkoutCheckIn, end: Date, now: Date) throws -> Bool {
                try DayStore.recordCheckIn(value, eventID: walk.id, notificationEnd: end, now: now, at: url)
            }
            XCTAssertFalse(try notify(.completed, end: walk.end.addingTimeInterval(-60), now: walk.end))
            XCTAssertFalse(try notify(.completed, end: walk.end, now: walk.start))
            XCTAssertTrue(try notify(.partial, end: walk.end, now: walk.end))
            let first = try Data(contentsOf: url)
            XCTAssertFalse(try notify(.completed, end: walk.end, now: walk.end))
            XCTAssertEqual(try Data(contentsOf: url), first)
            XCTAssertEqual(try Data(contentsOf: snapshot), unreadable)
            try original.write(to: snapshot)
            walk.checkIn = .partial
            XCTAssertEqual(try DayStore.load(from: url), [walk])
        }
    }

    func testManualCorrectionPersistsAndStaleNormalSaveCannotReplaceIt() throws {
        try withCalendar { url in
            let walk = event()
            try DayStore.save([walk], to: url)
            func record(_ value: WorkoutCheckIn, now: Date) throws -> Bool {
                try DayStore.recordCheckIn(value, eventID: walk.id, now: now, at: url)
            }
            XCTAssertFalse(try record(.rest, now: start.addingTimeInterval(-1)))
            XCTAssertTrue(try record(.rest, now: start))
            XCTAssertFalse(try record(.rest, now: start))
            XCTAssertTrue(try record(.partial, now: start))
            var staleEdit = walk
            staleEdit.notes = "수정"
            XCTAssertThrowsError(try DayStore.save([staleEdit], to: url, replacing: [walk]))
            var expected = walk
            expected.checkIn = .partial
            XCTAssertEqual(try DayStore.load(from: url), [expected])
        }
    }

    func testIgnoresDeletedDisabledNonExerciseAndExternalActions() throws {
        try withCalendar { url in
            let walk = event()
            func notify(_ id: String) throws -> Bool {
                try DayStore.recordCheckIn(.completed, eventID: id, notificationEnd: walk.end, now: walk.end, at: url)
            }
            XCTAssertFalse(try notify(walk.id))
            var disabled = walk
            disabled.checkInReminder = nil
            var work = disabled
            work.id = "work"
            work.category = .work
            var device = disabled
            device.id = "device:walk"
            device.external = true
            let events = [disabled, work, device]
            try DayStore.save(events, to: url)
            for row in events { XCTAssertFalse(try notify(row.id)) }
            XCTAssertFalse(try DayStore.recordCheckIn(.partial, eventID: work.id, now: walk.end, at: url))
            XCTAssertFalse(try DayStore.recordCheckIn(.partial, eventID: device.id, now: walk.end, at: url))
            XCTAssertEqual(try DayStore.load(from: url), events)
            XCTAssertTrue(try DayStore.recordCheckIn(.rest, eventID: disabled.id, now: walk.end, at: url))
            try DayStore.save([], to: url)
            XCTAssertFalse(try notify(disabled.id))
        }
    }

    func testLegacyCalendarAcceptsManualCheckInAndPreservesOtherEvents() throws {
        try withCalendar { url in
            let legacy = """
            {"version":1,"events":[{"id":"walk","title":"산책","category":"exercise","start":0,"end":3600,"allDay":false,"location":"","notes":"강변","external":false},{"id":"meeting","title":"회의","category":"work","start":3600,"end":7200,"allDay":false,"location":"","notes":"","external":false}]}
            """
            try Data(legacy.utf8).write(to: url)
            var expected = try DayStore.load(from: url)
            XCTAssertNil(expected[0].checkInReminder)
            XCTAssertNil(expected[0].checkIn)
            XCTAssertTrue(try DayStore.recordCheckIn(.rest, eventID: "walk", now: start, at: url))
            expected[0].checkIn = .rest
            XCTAssertEqual(try DayStore.load(from: url), expected)
        }
    }

    func testChangingCategoryOrDisablingReminderInvalidatesEarlierNotification() throws {
        try withCalendar { url in
            let original = event()
            try DayStore.save([original], to: url)
            var changed = original
            changed.category = .personal
            XCTAssertThrowsError(try DayStore.save([changed], to: url))
            changed.checkInReminder = nil
            try DayStore.save([changed], to: url, replacing: [original])
            XCTAssertFalse(try DayStore.recordCheckIn(.rest, eventID: original.id, notificationEnd: original.end,
                                                      now: original.end, at: url))
            XCTAssertEqual(try DayStore.load(from: url), [changed])
        }
    }

    func testUnsupportedOrDamagedCalendarIsPreservedOnNotification() throws {
        try withCalendar { url in
            for input in ["broken", "{\"version\":99,\"events\":[]}"] {
                let data = Data(input.utf8)
                try data.write(to: url)
                XCTAssertThrowsError(try DayStore.recordCheckIn(.rest, eventID: "walk", at: url))
                XCTAssertEqual(try Data(contentsOf: url), data)
            }
        }
    }

    func testOpenEditorMergesItsNotesWithIncomingCheckIn() throws {
        let original = event()
        var latest = original
        latest.checkIn = .partial
        var edited = original
        edited.notes = "다음에는 공원까지"
        var expected = edited
        expected.checkIn = .partial
        XCTAssertEqual(try mergeEventEdit(edited, original: original, latest: latest, now: start), expected)
        edited.checkIn = .completed
        XCTAssertThrowsError(try mergeEventEdit(edited, original: original, latest: latest, now: start))
    }

    func testConcurrentCheckInDoesNotFollowEditedEventIntoOtherCategoryOrFuture() throws {
        let original = event()
        var latest = original
        latest.checkIn = .rest
        var personal = original
        personal.category = .personal
        personal.checkInReminder = nil
        XCTAssertEqual(try mergeEventEdit(personal, original: original, latest: latest, now: start), personal)
        var future = original
        future.start = original.end
        future.end = original.end.addingTimeInterval(600)
        XCTAssertEqual(try mergeEventEdit(future, original: original, latest: latest, now: start), future)
    }
}
