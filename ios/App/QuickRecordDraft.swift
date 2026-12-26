import Foundation

struct QuickRecordDraft: Equatable {
    let openedAt: Date
    var endedAt: Date {
        didSet {
            if let selectedWorkout, !canLink(selectedWorkout) { self.selectedWorkout = nil }
        }
    }
    var title = ""
    var manualActivityName: String?
    var category: EventCategory {
        didSet {
            if category != .exercise { selectedWorkout = nil }
        }
    }
    var minutesText = "1"
    var note = ""
    var selectedWorkout: DayEvent?

    private let newEventID = UUID().uuidString
    private let calendar: Calendar

    init(now: Date, category: EventCategory, calendar: Calendar = .autoupdatingCurrent) {
        openedAt = now
        endedAt = now
        self.category = category
        self.calendar = calendar
    }

    var minutes: Int? {
        let text = minutesText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.allSatisfy(\.isNumber), let value = Int(text),
              WorkoutRecord.minuteRange.contains(value) else { return nil }
        return value
    }

    var event: DayEvent? {
        guard endedAt <= openedAt, let minutes else { return nil }
        let newNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if var original = selectedWorkout {
            guard category == .exercise, canLink(original) else { return nil }
            var workout = original.workout ?? WorkoutRecord()
            workout.actualMinutes = minutes
            original.workout = workout
            if original.checkIn == .rest { original.checkIn = nil }
            if !newNote.isEmpty {
                original.notes += original.notes.isEmpty ? newNote : "\n" + newNote
            }
            return original
        }
        var cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if category == .exercise, cleanTitle.isEmpty { cleanTitle = manualActivityName ?? "" }
        guard !cleanTitle.isEmpty else { return nil }
        return DayEvent(id: newEventID, title: cleanTitle, category: category,
                        start: endedAt.addingTimeInterval(-TimeInterval(minutes * 60)), end: endedAt,
                        allDay: false, location: "", notes: newNote,
                        workout: category == .exercise ? WorkoutRecord(actualMinutes: minutes, manualActivityName: manualActivityName) : nil)
    }

    static func dayForRecord(endingAt end: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        // The end of a timed event is exclusive, so an activity ending at midnight belongs to yesterday.
        calendar.startOfDay(for: end) == end ? end.addingTimeInterval(-1) : end
    }

    static func eligibleWorkouts(in events: [DayEvent], endingAt end: Date,
                                 calendar: Calendar = .autoupdatingCurrent) -> [DayEvent] {
        let recordDate = dayForRecord(endingAt: end, calendar: calendar)
        guard let day = calendar.dateInterval(of: .day, for: recordDate) else { return [] }
        return events.filter { canLink($0, on: day) }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private func canLink(_ event: DayEvent) -> Bool {
        let recordDate = Self.dayForRecord(endingAt: endedAt, calendar: calendar)
        guard let day = calendar.dateInterval(of: .day, for: recordDate) else { return false }
        return Self.canLink(event, on: day)
    }

    private static func canLink(_ event: DayEvent, on day: DateInterval) -> Bool {
        event.category == .exercise && !event.external && event.workout?.actualMinutes == nil &&
            event.workout?.healthWorkoutID == nil && event.start < day.end && event.end > day.start
    }
}
