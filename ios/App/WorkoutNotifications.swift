import Foundation
import UserNotifications
import WidgetKit

extension Notification.Name {
    static let workoutCheckInDidChange = Notification.Name("dayfold.workout.checkInDidChange")
    static let workoutCheckInOpen = Notification.Name("dayfold.workout.checkInOpen")
    static let workoutNotificationIssue = Notification.Name("dayfold.workout.notificationIssue")
}

struct WorkoutReminder: Equatable {
    static let prefix = "dayfold.workout.checkin."
    private static let categoryID = "DAYFOLD_WORKOUT_CHECK_IN"
    private static let titledKey = "titled"
    let eventID: String
    let end: Date
    /// Present only while titles may appear on the lock screen.
    let title: String?
    var identifier: String { Self.prefix + eventID }

    /// The choice made in settings. Titles stay hidden until the person shows them.
    static var hidesTitles: Bool { DayStore.defaults?.object(forKey: "hideLockTitles") as? Bool ?? true }

    static func showsTitle(_ request: UNNotificationRequest) -> Bool {
        request.content.userInfo[titledKey] as? Bool == true
    }

    // The title only changes the wording. The event and its end decide which reminder this is.
    static func == (first: Self, second: Self) -> Bool {
        first.eventID == second.eventID && first.end == second.end
    }

    init?(_ event: DayEvent) {
        guard !event.external, event.category == .exercise, !event.allDay,
              event.checkInReminder == true, event.checkIn == nil else { return nil }
        eventID = event.id
        end = event.end
        title = Self.hidesTitles ? nil : event.title
    }

    init?(request: UNNotificationRequest) {
        let info = request.content.userInfo
        guard request.content.categoryIdentifier == Self.categoryID,
              let id = info["eventID"] as? String, !id.isEmpty, request.identifier == Self.prefix + id,
              let seconds = info["end"] as? Double, seconds.isFinite else { return nil }
        eventID = id
        end = Date(timeIntervalSinceReferenceDate: seconds)
        title = nil
    }

    static var category: UNNotificationCategory {
        let actions = WorkoutCheckIn.allCases.map {
            UNNotificationAction(identifier: prefix + $0.rawValue, title: $0.label, options: [])
        }
        return UNNotificationCategory(identifier: categoryID, actions: actions,
                                      intentIdentifiers: [], options: [])
    }

    static func outcome(for action: String) -> WorkoutCheckIn? {
        guard action.hasPrefix(prefix) else { return nil }
        return WorkoutCheckIn(rawValue: String(action.dropFirst(prefix.count)))
    }

    static func upcoming(in events: [DayEvent], now: Date, otherPendingCount: Int) -> [WorkoutReminder] {
        let free = max(0, 64 - otherPendingCount)
        let sorted = events.compactMap(Self.init).filter { $0.end > now }.sorted {
            ($0.end, $0.eventID) < ($1.end, $1.eventID)
        }
        return Array(sorted.prefix(free))
    }

    /// Names the day and time it ended, so the question still fits when it is read the next day.
    var question: String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.month, .day, .hour, .minute], from: end)
        let time = String(format: "%d월 %d일 %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
        return time + "에 끝난 " + (title.map { "‘" + $0 + "’ " } ?? "") + "운동은 어땠어요?"
    }

    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "운동 확인"
        content.body = question
        content.categoryIdentifier = Self.categoryID
        content.threadIdentifier = Self.categoryID
        content.sound = .default
        content.userInfo = ["eventID": eventID, "end": end.timeIntervalSinceReferenceDate, Self.titledKey: title != nil]

        // Timed events represent instants. Travel and DST must not move their check-in.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let delivery = Date(timeIntervalSinceReferenceDate: ceil(end.timeIntervalSinceReferenceDate))
        let parts = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
                                            from: delivery)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }
}

struct WorkoutReminderChanges {
    let removePending: [String]
    let removeDelivered: [String]
    let schedule: [WorkoutReminder]
    let unscheduled: Int

    init(events: [DayEvent], pending: [UNNotificationRequest], delivered: [UNNotificationRequest],
         allowed: Bool, now: Date, calendar: Calendar = .autoupdatingCurrent, routines: RoutineState? = nil) {
        let owned = pending.filter { $0.identifier.hasPrefix(WorkoutReminder.prefix) }
        let routinePending = pending.filter { $0.identifier.hasPrefix(RoutineReminderSlot.prefix) }
        var otherCount = pending.count - owned.count
        if allowed, let routines {
            // Share the queue when both features are busy. Unused shares can be borrowed,
            // but speculative bridge dates must yield to a real upcoming workout.
            let foreign = otherCount - routinePending.count
            let primaryRoutines = RoutineReminderPlan(state: routines, now: now, calendar: calendar, capacity: 0).primaryCount
            otherCount = foreign + min(primaryRoutines, max(0, 64 - foreign) / 2)
        }
        let desired = allowed ? WorkoutReminder.upcoming(in: events, now: now, otherPendingCount: otherCount) : []
        unscheduled = allowed ? events.lazy.compactMap(WorkoutReminder.init).filter { $0.end > now }.count - desired.count : 0
        let desiredIDs = Set(desired.map(\.identifier))
        var remove = owned.map(\.identifier).filter { !desiredIDs.contains($0) }
        let foreign = pending.count - owned.count - routinePending.count
        let remaining = max(0, 64 - foreign - desired.count)
        if allowed, let routines, routinePending.count > remaining {
            let retained = RoutineReminderPlan(state: routines, now: now, calendar: calendar, capacity: remaining)
            let retainedIDs = Set(retained.slots.map(\.identifier))
            remove.append(contentsOf: routinePending.map(\.identifier).filter { !retainedIDs.contains($0) })
        }
        removePending = remove
        let existing = Dictionary(uniqueKeysWithValues: owned.compactMap(WorkoutReminder.init(request:)).map { ($0.eventID, $0) })
        // The same reminder is replaced in place when its wording changes, for example after hiding titles.
        let wording = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0.content.body) })
        schedule = desired.filter { existing[$0.eventID] != $0 || wording[$0.identifier] != $0.question }

        // Keep unanswered notifications for today. Clear deleted, moved and recorded workouts.
        let today = calendar.startOfDay(for: now)
        let current = Dictionary(uniqueKeysWithValues: events.compactMap(WorkoutReminder.init).map { ($0.eventID, $0) })
        removeDelivered = delivered.compactMap { request in
            guard request.identifier.hasPrefix(WorkoutReminder.prefix) else { return nil }
            if WorkoutReminder.hidesTitles, WorkoutReminder.showsTitle(request) { return request.identifier }
            if allowed, let old = WorkoutReminder(request: request),
               old.end >= today, current[old.eventID] == old { return nil }
            return request.identifier
        }
    }
}

@MainActor
protocol ReminderQueue: AnyObject {
    func allowsReminders() async -> Bool
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func deliveredNotifications() async -> [UNNotification]
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: ReminderQueue {
    func allowsReminders() async -> Bool {
        switch await notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }
}

struct ReminderQueueSnapshot {
    var pending: [UNNotificationRequest]
    let delivered: [UNNotification]
    let authorized: Bool
    let routines: Result<RoutineState, Error>
}

@MainActor
final class WorkoutNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WorkoutNotifications()
    private let queue: ReminderQueue
    private let loadEvents: () throws -> [DayEvent]
    private let loadRoutines: () throws -> RoutineState
    private let issueKey = "workoutNotificationIssue"
    private var refreshRequested = false
    private var refreshTask: Task<Void, Never>?
    private var lastSchedulingIssue: String?
    private var pendingOpenEventID: String?
    private var hidTitles = WorkoutReminder.hidesTitles

    init(queue: ReminderQueue = UNUserNotificationCenter.current(),
         loadEvents: @escaping () throws -> [DayEvent] = { try DayStore.load(includingLinkedWorkouts: false) },
         loadRoutines: @escaping () throws -> RoutineState = { try JournalStore.routineState() }) {
        self.queue = queue
        self.loadEvents = loadEvents
        self.loadRoutines = loadRoutines
    }

    func register() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            let workout = WorkoutReminder.category
            let others = await center.notificationCategories().filter { $0.identifier != workout.identifier }
            center.setNotificationCategories(Set(others).union([workout]))
        }
        watchTitleChoice()
    }

    /// Waiting reminders already hold their text, so hiding titles in settings has to rewrite them.
    func watchTitleChoice() {
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsDidChange),
                                               name: UserDefaults.didChangeNotification, object: nil)
    }

    // Defaults can change on any thread.
    @objc nonisolated private func defaultsDidChange() {
        Task { @MainActor [weak self] in self?.refreshAfterTitleChoice() }
    }

    private func refreshAfterTitleChoice() {
        guard hidTitles != WorkoutReminder.hidesTitles else { return }
        hidTitles.toggle()
        refresh()
    }

    func requestPermission() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            return try await center.requestAuthorization(options: [.alert, .sound])
        }
        return await isAuthorized()
    }

    func isAuthorized() async -> Bool {
        await queue.allowsReminders()
    }

    func takeOpenedEventID() -> String? {
        defer { pendingOpenEventID = nil }
        return pendingOpenEventID
    }

    func takeIssue() -> String? {
        let defaults = UserDefaults.standard
        let issue = defaults.string(forKey: issueKey)
        defaults.removeObject(forKey: issueKey)
        return issue
    }

    private func report(_ message: String) {
        // A background action can finish before the home screen subscribes.
        UserDefaults.standard.set(message, forKey: issueKey)
        NotificationCenter.default.post(name: .workoutNotificationIssue, object: nil)
    }

    @discardableResult
    func refresh() -> Task<Void, Never> {
        refreshRequested = true
        if let refreshTask { return refreshTask }
        let task = Task {
            while refreshRequested {
                refreshRequested = false
                await reconcile()
            }
            refreshTask = nil
        }
        refreshTask = task
        return task
    }

    private func reconcile() async {
        let pending = await queue.pendingNotificationRequests()
        let delivered = await queue.deliveredNotifications()
        let allowed = await queue.allowsReminders()
        // Read local records after the system queries so a superseded pass never uses stale data.
        guard !refreshRequested else { return }
        func needsRecords(for prefix: String) -> Bool {
            allowed || pending.contains { $0.identifier.hasPrefix(prefix) }
                || delivered.contains { $0.request.identifier.hasPrefix(prefix) }
        }
        // With permission off and no owned requests, there is nothing to reconcile on disk.
        let routines: Result<RoutineState, Error> = needsRecords(for: RoutineReminderSlot.prefix)
            ? Result(catching: loadRoutines) : .success(RoutineState())
        var snapshot = ReminderQueueSnapshot(pending: pending, delivered: delivered, authorized: allowed,
                                            routines: routines)
        var pendingMayHaveChanged = false
        do {
            let events = needsRecords(for: WorkoutReminder.prefix) ? try loadEvents() : []
            // An unreadable journal reserves every outstanding routine slot.
            let changes = WorkoutReminderChanges(events: events, pending: pending, delivered: delivered.map(\.request),
                                                allowed: allowed, now: Date(), routines: try? snapshot.routines.get())
            if !changes.removePending.isEmpty {
                pendingMayHaveChanged = true
                queue.removePendingNotificationRequests(withIdentifiers: changes.removePending)
            }
            if !changes.removeDelivered.isEmpty {
                queue.removeDeliveredNotifications(withIdentifiers: changes.removeDelivered)
            }
            for reminder in changes.schedule where reminder.end > Date() {
                guard !refreshRequested else { return }
                pendingMayHaveChanged = true
                try await queue.add(reminder.request)
            }
            guard !refreshRequested else { return }
            let message: String? = changes.unscheduled > 0
                ? "알림 예약 한도에 도달했어요. 가까운 운동부터 예약하고, 앱을 열면 남은 알림을 다시 확인해요." : nil
            if let message, lastSchedulingIssue != message { report(message) }
            lastSchedulingIssue = message
        } catch {
            guard !refreshRequested else { return }
            let message = "운동 알림을 갱신하지 못했어요. 잠금을 해제한 뒤 Dayfold를 다시 열어 주세요."
            if lastSchedulingIssue != message { report(message) }
            lastSchedulingIssue = message
        }

        guard !refreshRequested else { return }
        // Capacity may differ after a partial failure. Only the pending list needs re-reading.
        if pendingMayHaveChanged, case .success = snapshot.routines {
            snapshot.pending = await queue.pendingNotificationRequests()
        }
        guard !refreshRequested else { return }
        await RoutineNotifications.shared.reconcile(snapshot, queue: queue, superseded: { self.refreshRequested })
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if RoutineNotifications.owns(notification.request) {
            return await RoutineNotifications.shared.presentation(for: notification)
        }
        guard let reminder = WorkoutReminder(request: notification.request) else { return [] }
        let events = try? DayStore.load(includingLinkedWorkouts: false)
        guard let event = events?.first(where: { $0.id == reminder.eventID }),
              WorkoutReminder(event) == reminder else { return [] }
        return [.list, .banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        if RoutineNotifications.owns(response.notification.request) {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                await RoutineNotifications.shared.open(response.notification)
            }
            return
        }
        guard let reminder = WorkoutReminder(request: response.notification.request) else { return }
        await handle(response.actionIdentifier, reminder: reminder)
    }

    private func handle(_ action: String, reminder: WorkoutReminder) async {
        if action == UNNotificationDefaultActionIdentifier {
            pendingOpenEventID = reminder.eventID
            NotificationCenter.default.post(name: .workoutCheckInOpen, object: nil)
            return
        }
        guard let result = WorkoutReminder.outcome(for: action) else { return }
        do {
            if try DayStore.recordCheckIn(result, eventID: reminder.eventID, notificationEnd: reminder.end) {
                WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
                NotificationCenter.default.post(name: .workoutCheckInDidChange, object: nil)
            }
            await refresh().value
        } catch {
            report("운동 스티커를 저장하지 못했어요. 잠금을 해제하고 일정에서 스티커를 다시 선택해 주세요.")
        }
    }
}
