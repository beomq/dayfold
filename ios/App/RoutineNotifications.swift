import Foundation
import UserNotifications

extension Notification.Name {
    static let routineNotificationOpen = Notification.Name("dayfold.routine.open")
    static let routineNotificationIssue = Notification.Name("dayfold.routine.notificationIssue")
}

struct RoutineReminderSlot {
    static let prefix = "dayfold.routine."
    let routineID: UUID
    let weekday: Int
    let minute: Int
    let day: String?  // nil schedules this weekday indefinitely
    let next: Date

    var identifier: String {
        Self.prefix + routineID.uuidString + "." + (day ?? "w\(weekday)")
    }

    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Dayfold"
        content.body = "오늘의 루틴을 확인할 시간이에요."
        content.sound = .default
        content.threadIdentifier = "dayfold.routines"
        content.userInfo = ["routine": routineID.uuidString, "minute": minute]
        var parts = DateComponents()
        if let day {
            let fields = day.split(separator: "-").compactMap { Int($0) }
            parts.calendar = Calendar(identifier: .gregorian)
            parts.year = fields[0]
            parts.month = fields[1]
            parts.day = fields[2]
            content.userInfo["day"] = day
        } else {
            parts.weekday = weekday
        }
        // Omit the time zone so the reminder uses the local wall clock after travel.
        parts.hour = minute / 60
        parts.minute = minute % 60
        parts.second = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: day == nil)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    func matches(_ request: UNNotificationRequest) -> Bool {
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return false }
        let parts = trigger.dateComponents
        return request.identifier == identifier && trigger.repeats == (day == nil)
            && parts.hour == minute / 60 && parts.minute == minute % 60
            && (request.content.userInfo["day"] as? String) == day
    }
}

struct RoutineReminderPlan {
    let slots: [RoutineReminderSlot]
    let primaryCount: Int
    var unscheduled: Int { max(0, primaryCount - slots.count) }

    private struct Series {
        let first: RoutineReminderSlot
        let following: (Date) -> RoutineReminderSlot?
    }

    init(state: RoutineState, now: Date, calendar: Calendar, capacity: Int) {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let today = DayRoutine.dayKey(now, calendar: civil)
        let relevantChecks = state.checks.filter { $0.day >= today || ($0.deferredToDay.map { $0 >= today } ?? false) }
        let checks = Dictionary(grouping: relevantChecks, by: \.routineID)
        let limit = max(0, min(capacity, 64))
        var series: [Series] = []
        for routine in state.routines {
            guard !routine.isOnDemand, let minute = routine.reminderMinutes,
                  routine.archivedDay.map({ $0 > today }) ?? true else { continue }
            let routineChecks = checks[routine.id] ?? []
            let days = Set(routineChecks.map(\.day))
            let start = Self.midnight(routine.startDay, in: civil) ?? now
            let destinations = Set(routineChecks.compactMap(\.deferredToDay)).subtracting(days)
            for key in destinations where key >= today && routine.isActive(on: key) {
                guard let date = Self.midnight(key, in: civil) else { continue }
                let weekday = civil.component(.weekday, from: date)
                // Regular weekdays already cover this occurrence, including a dated bridge.
                guard !routine.weekdays.contains(weekday),
                      let fire = civil.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date,
                                            matchingPolicy: .strict, repeatedTimePolicy: .first),
                      civil.isDate(fire, inSameDayAs: date), fire > now else { continue }
                let slot = RoutineReminderSlot(routineID: routine.id, weekday: weekday, minute: minute, day: key, next: fire)
                series.append(Series(first: slot, following: { _ in nil }))
            }
            for weekday in routine.weekdays {
                let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0, weekday: weekday)
                func next(after date: Date) -> Date? {
                    civil.nextDate(after: date, matching: time, matchingPolicy: .strict, repeatedTimePolicy: .first)
                }
                guard let natural = next(after: now) else { continue }
                let naturalDay = DayRoutine.dayKey(natural, calendar: civil)
                let hasUpcomingCheck = days.contains { key in
                    guard key >= naturalDay, let date = Self.midnight(key, in: civil) else { return false }
                    return civil.component(.weekday, from: date) == weekday
                }
                func slot(at date: Date, repeating: Bool) -> RoutineReminderSlot {
                    RoutineReminderSlot(routineID: routine.id, weekday: weekday, minute: minute,
                                        day: repeating ? nil : DayRoutine.dayKey(date, calendar: civil), next: date)
                }
                if naturalDay >= routine.startDay && routine.archivedDay == nil && !hasUpcomingCheck {
                    series.append(Series(first: slot(at: natural, repeating: true), following: { _ in nil }))
                    continue
                }
                // The system cannot give a weekly trigger a lower bound or skip one date.
                // Bridge only the affected weekdays with dated requests until the next refresh.
                func following(_ after: Date) -> RoutineReminderSlot? {
                    var cursor = after
                    while let date = next(after: cursor) {
                        let key = DayRoutine.dayKey(date, calendar: civil)
                        if let archived = routine.archivedDay, key >= archived { return nil }
                        if !days.contains(key) { return slot(at: date, repeating: false) }
                        cursor = date
                    }
                    return nil
                }
                if let first = following(max(now, start.addingTimeInterval(-1))) {
                    series.append(Series(first: first, following: following))
                }
            }
        }
        // Give each weekday a first occurrence before adding additional bridge dates.
        let ordered = { (a: RoutineReminderSlot, b: RoutineReminderSlot) in
            (a.next, a.identifier) < (b.next, b.identifier)
        }
        let first = series.map(\.first).sorted(by: ordered)
        var chosen = Array(first.prefix(limit))
        primaryCount = first.count
        if chosen.count < limit {
            var extra = series.compactMap { stream in
                stream.following(stream.first.next).map { (stream, $0) }
            }
            while chosen.count < limit, let index = extra.indices.min(by: { ordered(extra[$0].1, extra[$1].1) }) {
                let (stream, slot) = extra.remove(at: index)
                chosen.append(slot)
                if let following = stream.following(slot.next) { extra.append((stream, following)) }
            }
        }
        slots = chosen.sorted(by: ordered)
    }

    static func midnight(_ day: String, in calendar: Calendar) -> Date? {
        let values = day.split(separator: "-").compactMap { Int($0) }
        guard values.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: values[0], month: values[1], day: values[2]))
    }
}

@MainActor
final class RoutineNotifications {
    static let shared = RoutineNotifications()
    private var openedDay: Date?
    private var issue: String?
    private var lastIssue: String?

    static func requestPermission() async throws -> Bool {
        try await WorkoutNotifications.shared.requestPermission()
    }

    nonisolated static func owns(_ request: UNNotificationRequest) -> Bool {
        request.identifier.hasPrefix(RoutineReminderSlot.prefix)
    }

    func refresh() { WorkoutNotifications.shared.refresh() }

    // Both features share one pass. Only workouts can change pending capacity before this point.
    func reconcile(_ snapshot: ReminderQueueSnapshot, queue: ReminderQueue, superseded: () -> Bool) async {
        guard !superseded() else { return }
        do {
            let state = try snapshot.routines.get()
            let owned = snapshot.pending.filter(Self.owns)
            let plan = RoutineReminderPlan(state: snapshot.authorized ? state : RoutineState(), now: Date(),
                                          calendar: .autoupdatingCurrent,
                                          capacity: 64 - (snapshot.pending.count - owned.count))
            let requests = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
            let keep = Set(plan.slots.map(\.identifier))
            let obsolete = requests.keys.filter { !keep.contains($0) }
            if !obsolete.isEmpty { queue.removePendingNotificationRequests(withIdentifiers: obsolete) }
            let old = snapshot.delivered.filter {
                Self.owns($0.request) && (!snapshot.authorized || !isCurrent($0, state: state)
                    || !Calendar.autoupdatingCurrent.isDateInToday($0.date))
            }.map { $0.request.identifier }
            if !old.isEmpty { queue.removeDeliveredNotifications(withIdentifiers: old) }
            for slot in plan.slots where !(requests[slot.identifier].map(slot.matches) ?? false) {
                guard !superseded() else { return }
                try await queue.add(slot.request)
            }
            guard !superseded() else { return }
            report(plan.unscheduled > 0 ? "예약 가능한 알림 수를 넘었어요. 가까운 루틴부터 예약했고, 앱을 열면 다시 확인해요." : nil)
        } catch {
            guard !superseded() else { return }
            report("루틴 알림을 갱신하지 못했어요. 기기 잠금을 해제하고 Dayfold를 다시 열어 주세요.")
        }
    }

    func presentation(for notification: UNNotification) -> UNNotificationPresentationOptions {
        guard let state = try? JournalStore.routineState(), isCurrent(notification, state: state) else { return [] }
        return [.list, .banner, .sound]
    }

    private func isCurrent(_ notification: UNNotification, state: RoutineState) -> Bool {
        guard let id = notification.request.content.userInfo["routine"] as? String,
              let minute = notification.request.content.userInfo["minute"] as? Int,
              let routine = state.routines.first(where: { $0.id.uuidString == id }),
              routine.reminderMinutes == minute else { return false }
        return !routine.isOnDemand && state.isScheduled(routine, on: notification.date)
            && state.check(routine, on: notification.date) == nil
    }

    func open(_ notification: UNNotification) {
        openedDay = notification.date
        NotificationCenter.default.post(name: .routineNotificationOpen, object: nil)
    }

    func takeOpenedDay() -> Date? {
        defer { openedDay = nil }
        return openedDay
    }

    func takeIssue() -> String? {
        defer { issue = nil }
        return issue
    }

    private func report(_ message: String?) {
        guard message != lastIssue else { return }
        lastIssue = message
        issue = message
        if message != nil { NotificationCenter.default.post(name: .routineNotificationIssue, object: nil) }
    }
}
