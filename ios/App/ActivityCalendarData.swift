import Foundation

struct ActivityDayGroups {
    let scheduled: [DayRoutine]
    let optional: [DayRoutine]

    init(state: RoutineState, day: Date, calendar: Calendar) {
        let key = DayRoutine.dayKey(day, calendar: calendar)
        let dated = state.routines(on: day, calendar: calendar)
        let datedIDs = Set(dated.map(\.id))
        let carried = Set(state.checks.filter { $0.deferredToDay == key }.map(\.routineID))
        scheduled = dated.filter { !$0.isOnDemand || carried.contains($0.id) }.sorted {
            ($0.timeMinutes ?? 1440, $0.title, $0.id.uuidString) < ($1.timeMinutes ?? 1440, $1.title, $1.id.uuidString)
        }
        let casual = dated.filter { $0.isOnDemand && !carried.contains($0.id) } +
            state.routines.filter { $0.isOnDemand && !datedIDs.contains($0.id) && $0.isActive(on: key) }
        optional = casual.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

struct ActivityCalendarSummary {
    struct DayCounts {
        var completed = 0
        var planned = 0
        var skipped = 0
        var deferred = 0

        var accessibilityValue: String {
            [(completed, "완료"), (planned, "예정"), (skipped, "건너뜀"), (deferred, "미룸")]
                .filter { $0.0 > 0 }.map { "\($0.1) \($0.0)건" }.joined(separator: ", ")
        }

        var symbols: String {
            [(completed, "✓"), (planned, "○"), (skipped, "−"), (deferred, "→")]
                .filter { $0.0 > 0 }.map(\.1).joined(separator: " ")
        }
    }

    private(set) var completed: [Date: Int] = [:]
    private(set) var planned: Set<Date> = []
    private(set) var annotations: [Date: DayCounts] = [:]
    private(set) var skipped = 0
    private(set) var deferred = 0

    init(state: RoutineState, day: Date, calendar: Calendar, period: Calendar.Component = .month) {
        guard let interval = calendar.dateInterval(of: period, for: day),
              let dayCount = calendar.dateComponents([.day], from: interval.start, to: interval.end).day else { return }
        let keys = DayRoutine.dayKey(interval.start, calendar: calendar)..<DayRoutine.dayKey(interval.end, calendar: calendar)
        var checksByDay: [String: [RoutineCheck]] = [:]
        for check in state.checks {
            if keys.contains(check.day) { checksByDay[check.day, default: []].append(check) }
            if let target = check.deferredToDay, keys.contains(target) { checksByDay[target, default: []].append(check) }
        }
        for offset in 0..<dayCount {
            guard let date = calendar.date(byAdding: .day, value: offset, to: interval.start) else { continue }
            let key = DayRoutine.dayKey(date, calendar: calendar)
            let checks = checksByDay[key] ?? []
            let datedState = RoutineState(routines: state.routines, checks: checks)
            var counts = DayCounts()
            let outcomes = Dictionary(uniqueKeysWithValues: checks.filter { $0.day == key }.map { ($0.routineID, $0.outcome) })
            for routine in datedState.routines(on: date, calendar: calendar) {
                switch outcomes[routine.id] {
                case .completed: counts.completed += 1
                case .skipped: counts.skipped += 1
                case .deferred: counts.deferred += 1
                case nil: counts.planned += 1
                }
            }
            if counts.completed > 0 { completed[date] = counts.completed }
            if counts.planned > 0 { planned.insert(date) }
            if counts.skipped > 0 || counts.deferred > 0 { annotations[date] = counts }
            skipped += counts.skipped
            deferred += counts.deferred
        }
    }
}
