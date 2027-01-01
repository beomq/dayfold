import UserNotifications
import XCTest
@testable import Dayfold

final class WorkoutNotificationTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

    /// A simulator may keep a choice from an earlier run. Every test starts with titles hidden and puts the choice back.
    override func setUpWithError() throws {
        try super.setUpWithError()
        try hideTitles(true)
    }

    private func exercise(_ id: String, endingIn seconds: Double) -> DayEvent {
        let end = now.addingTimeInterval(seconds)
        var event = DayEvent(id: id, title: "공개하지 않을 제목", category: .exercise,
                             start: end.addingTimeInterval(-1_800), end: end, allDay: false,
                             location: "장소", notes: "개인 메모")
        event.checkInReminder = true
        return event
    }

    func testPlansOnlyFutureOptedInLocalTimedWorkoutsInChronologicalOrder() {
        let first = exercise("a", endingIn: 5)
        let tied = exercise("b", endingIn: 5)
        let later = exercise("later", endingIn: 10)
        var optedOut = first; optedOut.checkInReminder = nil
        var external = first; external.external = true
        var allDay = first; allDay.allDay = true
        var other = first; other.category = .personal
        var recorded = first; recorded.checkIn = .rest
        let input = [later, tied, external, exercise("past", endingIn: -1), allDay, other,
                     optedOut, recorded, first, exercise("endingNow", endingIn: 0)]
        let plans = WorkoutReminder.upcoming(in: input, now: now, otherPendingCount: 62)
        XCTAssertEqual(plans.map(\.eventID), ["a", "b"])
        XCTAssertTrue(WorkoutReminder.upcoming(in: input, now: now, otherPendingCount: 65).isEmpty)
        XCTAssertEqual(WorkoutReminder.upcoming(in: input, now: now, otherPendingCount: 0).map(\.eventID),
                       ["a", "b", "later"])
    }

    func testRequestIsOneShotAtEndAndResponsesCanValidateExactEventVersion() throws {
        let event = exercise("local/운동", endingIn: 7200.25)
        let reminder = try XCTUnwrap(WorkoutReminder(event))
        let request = reminder.request
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        let scheduled = try XCTUnwrap(trigger.dateComponents.calendar?.date(from: trigger.dateComponents))
        XCTAssertEqual(scheduled.timeIntervalSince(event.end), 0.75, accuracy: 0.001)
        XCTAssertEqual(WorkoutReminder(request: request), reminder)
        XCTAssertEqual(request.identifier, reminder.identifier)
        XCTAssertFalse(request.content.body.contains(event.title))
        XCTAssertFalse(request.content.body.contains(event.location))
        XCTAssertFalse(request.content.body.contains(event.notes))

        var moved = event
        moved.end = moved.end.addingTimeInterval(180)
        XCTAssertEqual(WorkoutReminder(moved)?.identifier, request.identifier)
        XCTAssertNotEqual(WorkoutReminder(moved), WorkoutReminder(request: request))

        let foreign = UNNotificationRequest(identifier: "unrelated", content: request.content, trigger: nil)
        XCTAssertNil(WorkoutReminder(request: foreign))
    }

    fileprivate func deliveryParts(_ request: UNNotificationRequest) -> DateComponents? {
        (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents
    }

    fileprivate func hideTitles(_ hidden: Bool) throws {
        let defaults = try XCTUnwrap(DayStore.defaults)
        let key = "hideLockTitles"
        let old = defaults.object(forKey: key)
        addTeardownBlock { defaults.set(old, forKey: key) }
        defaults.set(hidden, forKey: key)
    }

    func testQuestionNamesTheEndAndHidesTheTitleUntilThePersonShowsIt() throws {
        let event = exercise("운동", endingIn: 7_200), next = exercise("다음 운동", endingIn: 93_600)
        let parts = Calendar(identifier: .gregorian).dateComponents([.month, .day, .hour, .minute], from: event.end)
        let time = String(format: "%d월 %d일 %02d:%02d", parts.month!, parts.day!, parts.hour!, parts.minute!)

        try hideTitles(true)
        let hidden = try XCTUnwrap(WorkoutReminder(event)).request
        XCTAssertTrue(hidden.content.body.contains(time))
        XCTAssertFalse(hidden.content.body.contains(event.title))
        XCTAssertNotEqual(hidden.content.title, "Dayfold")
        XCTAssertNotEqual(hidden.content.body, WorkoutReminder(next)?.request.content.body)

        try hideTitles(false)
        let shown = try XCTUnwrap(WorkoutReminder(event)).request
        XCTAssertTrue(shown.content.body.contains(time))
        XCTAssertTrue(shown.content.body.contains(event.title))
        for request in [hidden, shown] {
            let words = request.content.title + request.content.subtitle + request.content.body
            XCTAssertFalse(words.contains(event.location))
            XCTAssertFalse(words.contains(event.notes))
        }
        XCTAssertEqual(deliveryParts(hidden), deliveryParts(shown))
        XCTAssertEqual(WorkoutReminder(request: shown), WorkoutReminder(event))
    }

    func testHidingTitlesRewritesWaitingRemindersInPlaceAndClearsShownOnes() throws {
        let waiting = exercise("예약", endingIn: 600), shown = exercise("도착", endingIn: -60)
        try hideTitles(false)
        let titled = [waiting, shown].compactMap(WorkoutReminder.init).map(\.request)
        func changes(pending: UNNotificationRequest) -> WorkoutReminderChanges {
            WorkoutReminderChanges(events: [waiting, shown], pending: [pending], delivered: [titled[1]], allowed: true, now: now)
        }
        XCTAssertTrue(changes(pending: titled[0]).schedule.isEmpty)
        XCTAssertTrue(changes(pending: titled[0]).removeDelivered.isEmpty)

        try hideTitles(true)
        let rewritten = changes(pending: titled[0])
        XCTAssertEqual(rewritten.schedule.map(\.identifier), [titled[0].identifier])
        XCTAssertTrue(rewritten.removePending.isEmpty)
        XCTAssertEqual(rewritten.removeDelivered, [titled[1].identifier])
        let replacement = try XCTUnwrap(rewritten.schedule.first).request
        XCTAssertFalse(replacement.content.body.contains(waiting.title))
        XCTAssertEqual(deliveryParts(replacement), deliveryParts(titled[0]))
        XCTAssertTrue(changes(pending: replacement).schedule.isEmpty)
    }

    func testExpandedActionsMapOneToOneToCheckIns() {
        let actions = WorkoutReminder.category.actions
        XCTAssertEqual(actions.map(\.title), ["다 했어요", "조금 했어요", "오늘은 쉬었어요"])
        XCTAssertEqual(actions.compactMap { WorkoutReminder.outcome(for: $0.identifier) },
                       [.completed, .partial, .rest])
        XCTAssertTrue(actions.allSatisfy { !$0.options.contains(.foreground) })
        XCTAssertNil(WorkoutReminder.outcome(for: UNNotificationDefaultActionIdentifier))
        XCTAssertNil(WorkoutReminder.outcome(for: "foreign.action"))
    }

    func testFutureWorkoutDisplacesTheLastBridgeWhenAll64SlotsAreInUse() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let today = DayRoutine.dayKey(now, calendar: cal)
        // Reminder later today is already complete. Its weekdays need six permanent
        // slots and a bridge of dated reminders for today's weekday.
        let item = DayRoutine(title: "루틴", weekdays: Set(1...7), startDay: today, reminderMinutes: 1439)
        let state = RoutineState(routines: [item], checks: [.init(routineID: item.id, day: today, journalID: nil)])
        let full = RoutineReminderPlan(state: state, now: now, calendar: cal, capacity: 64)
        XCTAssertEqual(full.slots.count, 64)
        let pending = full.slots.map(\.request)
        let soon = exercise("soon", endingIn: 3600)
        let changes = WorkoutReminderChanges(events: [soon], pending: pending, delivered: [], allowed: true,
                                            now: now, calendar: cal, routines: state)
        XCTAssertEqual(changes.schedule.map(\.eventID), ["soon"])
        XCTAssertEqual(changes.removePending, [try XCTUnwrap(full.slots.last?.identifier)])
    }

    func testNewRoutineGetsRoomAmong64WorkoutsAndForeignRequestsStayProtected() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let item = DayRoutine(title: "독서", weekdays: [2], startDay: "2001-01-01", reminderMinutes: 840)
        let state = RoutineState(routines: [item])
        let workouts = (1...64).map { exercise("workout-\($0)", endingIn: Double($0) * 3600) }
        let occupied = workouts.compactMap(WorkoutReminder.init).map(\.request)
        let changes = WorkoutReminderChanges(events: workouts, pending: occupied, delivered: [], allowed: true,
                                            now: now, calendar: cal, routines: state)
        XCTAssertEqual(changes.removePending, [occupied.last!.identifier])
        XCTAssertEqual(changes.unscheduled, 1)
        let foreign = (1...64).map { UNNotificationRequest(identifier: "other-\($0)", content: UNMutableNotificationContent(), trigger: nil) }
        let noSpace = WorkoutReminderChanges(events: workouts, pending: foreign, delivered: [], allowed: true,
                                            now: now, calendar: cal, routines: state)
        XCTAssertTrue(noSpace.removePending.isEmpty)
        XCTAssertTrue(noSpace.schedule.isEmpty)
        XCTAssertEqual(noSpace.unscheduled, 64)
    }

    func testFullWeeklyRoutineQueueAlsoMakesRoomForNewWorkout() {
        let routines = (0..<64).map { (minute: Int) in
            DayRoutine(title: "루틴 \(minute)", weekdays: [2], startDay: "2001-01-01", reminderMinutes: minute)
        }
        let state = RoutineState(routines: routines)
        let pending = RoutineReminderPlan(state: state, now: now, calendar: .current, capacity: 64).slots.map(\.request)
        let new = exercise("early", endingIn: 120)
        let changed = WorkoutReminderChanges(events: [new], pending: pending, delivered: [], allowed: true,
                                            now: now, routines: state)
        XCTAssertEqual(changed.schedule.map(\.eventID), ["early"])
        XCTAssertEqual(changed.removePending.count, 1)
        XCTAssertTrue(pending.contains { $0.identifier == changed.removePending.first })
    }

    func testReconcileCancelsAndReplacesOnlyOurChangedRequests() throws {
        let removed = exercise("deleted", endingIn: 300)
        let moved = exercise("moved", endingIn: 500)
        let unchanged = exercise("same", endingIn: 600)
        let responded = exercise("sticker", endingIn: -90)
        var edited = moved
        edited.end = edited.end.addingTimeInterval(4_500)
        var checked = responded
        checked.checkIn = .partial
        let requests = [removed, moved, unchanged, responded].compactMap(WorkoutReminder.init).map(\.request)
        let foreign = UNNotificationRequest(identifier: "unrelated", content: UNMutableNotificationContent(), trigger: nil)
        let pending = Array(requests.prefix(3)) + [foreign]
        let delivered = [requests[3], foreign]
        let changes = WorkoutReminderChanges(events: [edited, unchanged, checked], pending: pending,
                                            delivered: delivered, allowed: true, now: now)
        XCTAssertEqual(changes.removePending, [requests[0].identifier])
        XCTAssertEqual(changes.removeDelivered, [requests[3].identifier])
        XCTAssertEqual(changes.schedule.compactMap(\.eventID), ["moved"])
        XCTAssertEqual(changes.schedule.first?.end, edited.end)

        let denied = WorkoutReminderChanges(events: [moved, unchanged, responded], pending: pending,
                                           delivered: delivered, allowed: false, now: now)
        XCTAssertEqual(Set(denied.removePending), Set(requests.prefix(3).map(\.identifier)))
        XCTAssertEqual(denied.removeDelivered, [requests[3].identifier])
        XCTAssertTrue(denied.schedule.isEmpty)
    }
}

@MainActor
private final class TestReminderQueue: ReminderQueue {
    var pending: [UNNotificationRequest] = []
    var pendingReads = 0
    var deliveredReads = 0
    var permissionReads = 0
    var allowed = true
    var onAdd: ((UNNotificationRequest) throws -> Void)?

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        pendingReads += 1
        return pending
    }

    func deliveredNotifications() async -> [UNNotification] {
        deliveredReads += 1
        return []
    }

    func allowsReminders() async -> Bool {
        permissionReads += 1
        return allowed
    }

    func add(_ request: UNNotificationRequest) async throws {
        try onAdd?(request)
        pending.removeAll { $0.identifier == request.identifier }
        pending.append(request)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        pending.removeAll { identifiers.contains($0.identifier) }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
}

extension WorkoutNotificationTests {
    @MainActor
    func testChangingTheTitleChoiceRewritesTheWaitingReminder() async throws {
        let queue = TestReminderQueue()
        var workout = exercise("이름", endingIn: 3600)
        workout.end = Date().addingTimeInterval(3600)
        workout.start = workout.end.addingTimeInterval(-1_800)
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: { [workout] }, loadRoutines: { RoutineState() })
        defer { queue.onAdd = nil }
        await scheduler.refresh().value
        let first = try XCTUnwrap(queue.pending.first)
        XCTAssertFalse(first.content.body.contains(workout.title))

        // Only the setting changes from here on. Nothing else asks for a refresh until the reminder was added again.
        scheduler.watchTitleChoice()
        for hidden in [false, true] {
            let rewritten = expectation(description: "hidden \(hidden)")
            queue.onAdd = { request in
                XCTAssertEqual(request.content.body.contains(workout.title), !hidden)
                rewritten.fulfill()
            }
            try hideTitles(hidden)
            await fulfillment(of: [rewritten], timeout: 5)
            await scheduler.refresh().value
            XCTAssertEqual(queue.pending.map(\.identifier), [first.identifier])
            let waiting = try XCTUnwrap(queue.pending.first)
            XCTAssertEqual(waiting.content.body.contains(workout.title), !hidden)
            XCTAssertEqual(deliveryParts(waiting), deliveryParts(first))
        }
    }

    @MainActor
    func testUnchangedRefreshReadsSystemAndBothFilesOnce() async {
        let queue = TestReminderQueue()
        let routine = DayRoutine(title: "독서", weekdays: [2], startDay: "2001-01-01", reminderMinutes: 540)
        let state = RoutineState(routines: [routine])
        queue.pending = RoutineReminderPlan(state: state, now: Date(), calendar: .current, capacity: 64).slots.map(\.request)
        queue.onAdd = { _ in XCTFail("같은 알림은 다시 예약하지 않는다") }
        var eventReads = 0
        var routineReads = 0
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: {
            eventReads += 1
            return []
        }, loadRoutines: {
            routineReads += 1
            return state
        })
        await scheduler.refresh().value
        XCTAssertEqual([queue.pendingReads, queue.deliveredReads, queue.permissionReads, eventReads, routineReads],
                       [1, 1, 1, 1, 1])
        XCTAssertEqual(queue.pending.count, 1)
    }

    @MainActor
    func testWithoutPermissionOrOwnedNotificationsNeitherFileIsOpened() async {
        let queue = TestReminderQueue()
        queue.allowed = false
        queue.pending = [UNNotificationRequest(identifier: "foreign", content: UNMutableNotificationContent(), trigger: nil)]
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: {
            XCTFail("운동 예약이 없으면 보호된 일정 파일을 열 필요가 없다")
            return []
        }, loadRoutines: {
            XCTFail("루틴 예약이 없으면 보호된 일지 파일을 열 필요가 없다")
            return RoutineState()
        })
        await scheduler.refresh().value
        XCTAssertEqual([queue.pendingReads, queue.deliveredReads, queue.permissionReads], [1, 1, 1])
        XCTAssertEqual(queue.pending.map(\.identifier), ["foreign"])
    }

    @MainActor
    func testWorkoutAddFailureUsesActualRemainingQueueAndStillSchedulesRoutine() async {
        let queue = TestReminderQueue()
        let routine = DayRoutine(title: "독서", weekdays: [2, 3], startDay: "2001-01-01", reminderMinutes: 540)
        let state = RoutineState(routines: [routine])
        var workout = exercise("운동", endingIn: 3600)
        workout.end = Date().addingTimeInterval(3600)
        workout.start = workout.end.addingTimeInterval(-1_800)
        queue.pending = (0..<62).map {
            UNNotificationRequest(identifier: "foreign-\($0)", content: UNMutableNotificationContent(), trigger: nil)
        }
        // Start with two free slots, then another feature takes one during the failed add.
        queue.onAdd = { request in
            if request.identifier.hasPrefix(WorkoutReminder.prefix) {
                queue.pending.append(UNNotificationRequest(identifier: "foreign-late", content: UNMutableNotificationContent(), trigger: nil))
                throw CocoaError(.fileWriteUnknown)
            }
        }
        defer { queue.onAdd = nil }
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: { [workout] }, loadRoutines: { state })
        let oldIssue = UserDefaults.standard.string(forKey: "workoutNotificationIssue")
        defer { UserDefaults.standard.set(oldIssue, forKey: "workoutNotificationIssue") }
        await scheduler.refresh().value
        XCTAssertEqual([queue.pendingReads, queue.deliveredReads, queue.permissionReads], [2, 1, 1])
        XCTAssertEqual(queue.pending.count, 64)
        XCTAssertEqual(queue.pending.filter(RoutineNotifications.owns).count, 1)
        XCTAssertTrue(queue.pending.contains { $0.identifier == "foreign-late" })
    }

    @MainActor
    func testUnreadableJournalKeepsExistingRoutineRequestAndAttemptsSingleRead() async {
        let queue = TestReminderQueue()
        let saved = UNNotificationRequest(identifier: RoutineReminderSlot.prefix + "saved", content: UNMutableNotificationContent(), trigger: nil)
        queue.pending = [saved]
        var routineReads = 0
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: { [] }, loadRoutines: {
            routineReads += 1
            throw CocoaError(.fileReadNoPermission)
        })
        await scheduler.refresh().value
        XCTAssertEqual(routineReads, 1)
        XCTAssertEqual(queue.pending.map(\.identifier), [saved.identifier])
    }

    @MainActor
    func testUnreadableWorkoutFileKeepsWorkoutAndStillSchedulesRoutine() async {
        let queue = TestReminderQueue()
        let saved = UNNotificationRequest(identifier: WorkoutReminder.prefix + "saved", content: UNMutableNotificationContent(), trigger: nil)
        queue.pending = [saved]
        let routine = DayRoutine(title: "운동 일지", weekdays: [4], startDay: "2001-01-01", reminderMinutes: 660)
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: {
            throw CocoaError(.fileReadNoPermission)
        }, loadRoutines: { RoutineState(routines: [routine]) })
        let oldIssue = UserDefaults.standard.string(forKey: "workoutNotificationIssue")
        defer { UserDefaults.standard.set(oldIssue, forKey: "workoutNotificationIssue") }
        await scheduler.refresh().value
        XCTAssertEqual(queue.pendingReads, 1)
        XCTAssertEqual(queue.pending.filter(RoutineNotifications.owns).count, 1)
        XCTAssertTrue(queue.pending.contains { $0.identifier == saved.identifier })
    }

    @MainActor
    func testNewRefreshDuringWorkoutAddReplacesOldRoutineSnapshot() async {
        let queue = TestReminderQueue()
        let routine = DayRoutine(title: "그만둔 루틴", weekdays: [2], startDay: "2001-01-01", reminderMinutes: 540)
        var state = RoutineState(routines: [routine])
        var workout = exercise("운동", endingIn: 3600)
        workout.end = Date().addingTimeInterval(3600)
        var routineReads = 0
        let scheduler = WorkoutNotifications(queue: queue, loadEvents: { [workout] }, loadRoutines: {
            routineReads += 1
            return state
        })
        queue.onAdd = { request in
            if request.identifier.hasPrefix(WorkoutReminder.prefix) {
                state = RoutineState()
                scheduler.refresh()
            } else {
                XCTFail("중간에 종료한 루틴을 이전 상태로 예약하면 안 된다")
            }
        }
        defer { queue.onAdd = nil }
        await scheduler.refresh().value
        XCTAssertEqual(routineReads, 2)
        XCTAssertEqual(queue.pending.map(\.identifier), [WorkoutReminder.prefix + workout.id])
    }
}
