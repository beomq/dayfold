import Foundation

struct DayRoutine: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var weekdays: Set<Int>
    var startDay: String
    var timeMinutes: Int?
    var reminderMinutes: Int?
    var isReading = false
    var bookTitle = ""
    var archivedDay: String?
    private(set) var onDemand: Bool?

    var isOnDemand: Bool {
        get { onDemand == true }
        set {
            onDemand = newValue ? true : nil
            if newValue {
                weekdays = []
                timeMinutes = nil
                reminderMinutes = nil
            } else if weekdays.isEmpty {
                weekdays = Set(1...7)
            }
        }
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        return civil
    }

    static func dayKey(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "2026-12-04" as people read it: 12월 4일.
    static func monthDay(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])월 \(parts[2])일" : key
    }

    static func isDayKey(_ value: String) -> Bool {
        guard value.utf8.count == 10 else { return false }
        let fields = value.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3, let year = Int(fields[0]), (1...9999).contains(year),
              let month = Int(fields[1]), let day = Int(fields[2]),
              String(format: "%04d-%02d-%02d", year, month, day) == value else { return false }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return DateComponents(year: year, month: month, day: day).isValidDate(in: utc)
    }

    var isValid: Bool {
        let clockRange = 0..<1440
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (isOnDemand ? weekdays.isEmpty && timeMinutes == nil && reminderMinutes == nil : !weekdays.isEmpty) &&
            weekdays.allSatisfy { (1...7).contains($0) } &&
            Self.isDayKey(startDay) && (archivedDay.map(Self.isDayKey) ?? true) &&
            (timeMinutes.map(clockRange.contains) ?? true) && (reminderMinutes.map(clockRange.contains) ?? true) &&
            (!isReading || !bookTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func isActive(on dayKey: String) -> Bool {
        dayKey >= startDay && (archivedDay.map { dayKey < $0 } ?? true)
    }

    func occurs(on day: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        isActive(on: Self.dayKey(day, calendar: calendar)) &&
            weekdays.contains(Self.gregorian(calendar).component(.weekday, from: day))
    }
}

enum RoutineOutcome: String, Codable {
    case completed, skipped, deferred
}

struct RoutineCheck: Codable, Equatable {
    let routineID: UUID
    let day: String
    let journalID: UUID?
    var snapshot: DayRoutine?
    private var recordedOutcome: RoutineOutcome?
    let reason: String?
    let deferredToDay: String?
    // Older completions have no revision. New ones can distinguish retries of undo from a later re-check.
    private let revision: UUID?
    var outcome: RoutineOutcome { recordedOutcome ?? .completed }

    init(routineID: UUID, day: String, journalID: UUID?, snapshot: DayRoutine? = nil,
         outcome: RoutineOutcome = .completed, reason: String? = nil, deferredToDay: String? = nil) {
        self.routineID = routineID
        self.day = day
        self.journalID = journalID
        self.snapshot = snapshot
        self.recordedOutcome = outcome == .completed ? nil : outcome
        self.reason = reason
        self.deferredToDay = deferredToDay
        self.revision = UUID()
    }

    var isValid: Bool {
        guard DayRoutine.isDayKey(day),
              snapshot.map({ $0.id == routineID && $0.isValid }) ?? true else { return false }
        switch outcome {
        case .completed:
            return reason == nil && deferredToDay == nil
        case .skipped:
            return journalID == nil && deferredToDay == nil
        case .deferred:
            guard let deferredToDay else { return false }
            return journalID == nil && DayRoutine.isDayKey(deferredToDay) && deferredToDay > day
        }
    }
}

struct RoutineState: Codable, Equatable {
    var routines: [DayRoutine] = []
    var checks: [RoutineCheck] = []

    var requiresActivityFormat: Bool {
        routines.contains(where: \.isOnDemand) || checks.contains { $0.outcome != .completed || $0.snapshot?.isOnDemand == true }
    }

    func check(_ routine: DayRoutine, on day: Date, calendar: Calendar = .autoupdatingCurrent) -> RoutineCheck? {
        let key = DayRoutine.dayKey(day, calendar: calendar)
        return checks.first { $0.routineID == routine.id && $0.day == key }
    }

    func isCompleted(_ routine: DayRoutine, on day: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        check(routine, on: day, calendar: calendar)?.outcome == .completed
    }

    func isScheduled(_ routine: DayRoutine, on day: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        let key = DayRoutine.dayKey(day, calendar: calendar)
        guard routine.isActive(on: key) else { return false }
        return routine.occurs(on: day, calendar: calendar) ||
            checks.contains { $0.routineID == routine.id && $0.deferredToDay == key }
    }

    func routines(on day: Date, calendar: Calendar = .autoupdatingCurrent) -> [DayRoutine] {
        let key = DayRoutine.dayKey(day, calendar: calendar)
        var recorded: [UUID: RoutineCheck] = [:]
        var carried = Set<UUID>()
        for check in checks {
            if check.day == key { recorded[check.routineID] = check }
            if check.deferredToDay == key { carried.insert(check.routineID) }
        }
        return routines.compactMap { current in
            if let check = recorded[current.id] {
                var display = check.snapshot ?? current
                display.archivedDay = current.archivedDay
                return display
            }
            if carried.contains(current.id), current.isActive(on: key) { return current }
            return current.occurs(on: day, calendar: calendar) ? current : nil
        }
    }

    var isValid: Bool {
        let ids = Set(routines.map(\.id))
        guard ids.count == routines.count, routines.allSatisfy(\.isValid) else { return false }
        var completed = [UUID: Set<String>]()
        return checks.allSatisfy { check in
            ids.contains(check.routineID) && check.isValid &&
                completed[check.routineID, default: []].insert(check.day).inserted
        }
    }
}
