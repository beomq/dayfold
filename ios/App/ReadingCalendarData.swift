import Foundation

struct ReadingCalendarRow: Identifiable {
    let id: String
    let entry: JournalEntry?
    let routine: DayRoutine?
    let check: RoutineCheck?
    let isRead: Bool

    var outcome: RoutineOutcome? { check?.outcome }
    var isPlanned: Bool { !isRead && outcome == nil }
    var title: String {
        if let entry, !entry.subject.isEmpty { return entry.subject }
        if let routine { return routine.bookTitle.isEmpty ? routine.title : routine.bookTitle }
        return "읽음"
    }
}

struct ReadingCalendarData {
    let calendar: Calendar
    private let today: Date
    private let byDay: [Date: [JournalEntry]]
    private let candidates: [DayRoutine]
    private let checksByDay: [String: [UUID: RoutineCheck]]
    private let incoming: [String: Set<UUID>]

    init(entries: [JournalEntry], routines: RoutineState, calendar: Calendar, now: Date = Date()) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        byDay = Dictionary(grouping: entries.filter { $0.kind == .reading }) {
            calendar.startOfDay(for: $0.day(in: calendar.timeZone))
        }
        let pastReaders = Set(routines.checks.filter { $0.snapshot?.isReading == true }.map(\.routineID))
        candidates = routines.routines.filter { $0.isReading || pastReaders.contains($0.id) }
        let ids = Set(candidates.map(\.id))
        var checks: [String: [UUID: RoutineCheck]] = [:]
        var carried: [String: Set<UUID>] = [:]
        for check in routines.checks where ids.contains(check.routineID) {
            checks[check.day, default: [:]][check.routineID] = check
            if let target = check.deferredToDay { carried[target, default: []].insert(check.routineID) }
        }
        checksByDay = checks
        incoming = carried
    }

    func quickMark(on day: Date) -> JournalEntry? {
        byDay[calendar.startOfDay(for: day)]?.first(where: \.isPlainReadingMark)
    }

    func rows(on date: Date) -> [ReadingCalendarRow] {
        let day = calendar.startOfDay(for: date)
        let key = DayRoutine.dayKey(day, calendar: calendar)
        let entries = byDay[day] ?? []
        var linkedJournals = Set<UUID>()
        var rows: [ReadingCalendarRow] = []
        for current in candidates {
            let check = checksByDay[key]?[current.id]
            var routine = check?.snapshot ?? current
            guard routine.isReading else { continue }
            routine.archivedDay = current.archivedDay
            let carried = incoming[key]?.contains(current.id) == true && current.isActive(on: key)
            guard check != nil || carried || current.occurs(on: day, calendar: calendar) else { continue }
            let entry = check?.journalID.flatMap { id in entries.first { $0.id == id } }
            if let entry { linkedJournals.insert(entry.id) }
            rows.append(ReadingCalendarRow(id: "routine-" + routine.id.uuidString, entry: entry, routine: routine,
                                           check: check, isRead: check?.outcome == .completed && day <= today))
        }
        for entry in entries.sorted(by: { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) })
            where !linkedJournals.contains(entry.id) {
            rows.append(ReadingCalendarRow(id: "entry-" + entry.id.uuidString, entry: entry, routine: nil,
                                           check: nil, isRead: day <= today))
        }
        // A quick day mark and a later book note describe the same reading day.
        if rows.contains(where: { $0.isRead && $0.entry?.isPlainReadingMark != true }) {
            rows.removeAll { $0.entry?.isPlainReadingMark == true }
        }
        return rows
    }

    func extraRows(on day: Date, visibleEventIDs: Set<String>) -> [ReadingCalendarRow] {
        rows(on: day).filter { row in
            if row.routine?.timeMinutes != nil { return false }
            if let eventID = row.entry?.eventID, visibleEventIDs.contains(eventID) { return false }
            return true
        }
    }

    func month(containing day: Date) -> (completed: [Date: Int], planned: Set<Date>) {
        var completed: [Date: Int] = [:]
        var planned = Set<Date>()
        guard let month = calendar.dateInterval(of: .month, for: day),
              let days = calendar.range(of: .day, in: .month, for: day) else { return (completed, planned) }
        for offset in 0..<days.count {
            guard let date = calendar.date(byAdding: .day, value: offset, to: month.start) else { continue }
            let rows = rows(on: date)
            let count = rows.filter(\.isRead).count
            if count > 0 { completed[date] = count }
            if rows.contains(where: \.isPlanned) { planned.insert(date) }
        }
        return (completed, planned)
    }
}
