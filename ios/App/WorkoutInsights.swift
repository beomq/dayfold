import Foundation

struct WorkoutTypeCount: Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

struct WorkoutPeriodSummary {
    let interval: DateInterval
    let count: Int
    let days: Int
    let timedCount: Int
    let attendedLessons: Int
    let seconds: Double
    let distribution: [WorkoutTypeCount]
    var minutes: Int { Int(seconds / 60) }
}

struct WorkoutInsights {
    let recordedEvents: [DayEvent]
    let dayCounts: [Date: Int]
    let plannedDays: Set<Date>
    private let calendar: Calendar
    private let now: Date
    private let days: [Date: [DayEvent]]
    let lessonAttendance: [Date: Int]
    private let activeDays: Set<Date>
    private let activeWeeks: Set<Date>

    init(events: [DayEvent], calendar: Calendar, now: Date = .now, attendedLessons: [Date: Int] = [:]) {
        var calendar = calendar
        calendar.firstWeekday = 1
        self.calendar = calendar
        self.now = now

        let sorted = events.filter { $0.category == .exercise && !$0.external }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        var ids = Set<String>()
        var healthIDs = Set<String>()
        var allDays: [Date: [DayEvent]] = [:]
        var records: [DayEvent] = []
        var counts: [Date: Int] = [:]
        var plans = Set<Date>()
        for event in sorted {
            guard ids.insert(event.id).inserted else { continue }
            if let healthID = event.workout?.healthWorkoutID,
               !healthIDs.insert(healthID.lowercased()).inserted { continue }
            let day = calendar.startOfDay(for: event.start)
            allDays[day, default: []].append(event)
            if Self.performed(event, by: now) {
                records.append(event)
                counts[day, default: 0] += 1
            } else if event.checkIn != .rest {
                plans.insert(day)
            }
        }
        days = allDays
        recordedEvents = records.reversed()
        dayCounts = counts
        plannedDays = plans
        let today = calendar.startOfDay(for: now)
        self.lessonAttendance = attendedLessons.filter { $0.key <= today && $0.value > 0 }
        activeDays = Set(counts.keys).union(lessonAttendance.keys)
        activeWeeks = Set(activeDays.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start })
    }

    private static func performed(_ event: DayEvent, by now: Date) -> Bool {
        guard event.start <= now, event.checkIn != .rest else { return false }
        return event.workout?.actualMinutes != nil || event.checkIn == .completed || event.checkIn == .partial
    }

    func didExercise(_ event: DayEvent) -> Bool {
        event.category == .exercise && !event.external && Self.performed(event, by: now)
    }

    static func kind(of event: DayEvent) -> String {
        event.workout?.activityName ?? "기타 운동"
    }

    static func duration(of event: DayEvent) -> Double? {
        event.workout?.healthMetrics?.durationSeconds ?? event.workout?.actualMinutes.map { Double($0) * 60 }
    }

    func events(on day: Date) -> [DayEvent] {
        days[calendar.startOfDay(for: day)] ?? []
    }

    func week(containing day: Date) -> WorkoutPeriodSummary { summary(.weekOfYear, containing: day) }

    func previousWeek(before day: Date) -> WorkoutPeriodSummary {
        week(containing: calendar.date(byAdding: .weekOfYear, value: -1, to: day) ?? day)
    }

    func month(containing day: Date) -> WorkoutPeriodSummary { summary(.month, containing: day) }

    private func summary(_ unit: Calendar.Component, containing date: Date) -> WorkoutPeriodSummary {
        let interval = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0)
        var day = interval.start
        var count = 0, daysWithActivity = 0, attendedLessons = 0
        var seconds = 0.0
        var timedCount = 0
        var kinds: [String: Int] = [:]
        while day < interval.end {
            if activeDays.contains(day) { daysWithActivity += 1 }
            attendedLessons += lessonAttendance[day, default: 0]
            if let workouts = days[day], let performedCount = dayCounts[day] {
                count += performedCount
                for event in workouts where didExercise(event) {
                    if let duration = Self.duration(of: event) {
                        timedCount += 1
                        seconds += duration
                    }
                    kinds[Self.kind(of: event), default: 0] += 1
                }
            }
            guard let next = calendar.dateInterval(of: .day, for: day)?.end, next > day else { break }
            day = next
        }
        var distribution: [WorkoutTypeCount] = kinds.map { WorkoutTypeCount(name: $0.key, count: $0.value) }
        distribution.sort { first, second in
            if first.count != second.count { return first.count > second.count }
            return first.name < second.name
        }
        return WorkoutPeriodSummary(interval: interval, count: count, days: daysWithActivity, timedCount: timedCount, attendedLessons: attendedLessons,
                                   seconds: seconds, distribution: distribution)
    }

    func streak(through date: Date) -> Int {
        let day = calendar.startOfDay(for: min(date, now))
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return 0 }
        var cursor = week.start
        var count = 0
        // A partially elapsed current week keeps the prior streak until Saturday ends.
        var checkDay = week.start
        while checkDay < day && !activeDays.contains(checkDay) {
            guard let next = calendar.dateInterval(of: .day, for: checkDay)?.end, next > checkDay else { break }
            checkDay = next
        }
        if activeDays.contains(checkDay) {
            count = 1
        } else if !calendar.isDate(now, equalTo: day, toGranularity: .weekOfYear) {
            return 0
        }
        while let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: cursor),
              previous < cursor, activeWeeks.contains(previous) {
            count += 1
            cursor = previous
        }
        return count
    }
}
