import Foundation

enum DayPlanning {
    static let blockMinutes = 25

    static func plannedSeconds(on day: Date, events: [DayEvent],
                               calendar: Calendar = .autoupdatingCurrent) -> [EventCategory: TimeInterval] {
        guard let bounds = calendar.dateInterval(of: .day, for: day) else { return [:] }
        let timed = events.filter { !$0.allDay && $0.start < bounds.end && $0.end > bounds.start }
        return Dictionary(grouping: timed, by: \.category).mapValues { group in
            occupiedIntervals(group, within: bounds).reduce(0) { $0 + $1.duration }
        }
    }

    static func nextBlock(on day: Date, after now: Date, events: [DayEvent],
                          routineStarts: [Date] = [],
                          calendar: Calendar = .autoupdatingCurrent) -> DateInterval? {
        Availability(on: day, events: events, routineStarts: routineStarts, calendar: calendar).nextBlock(after: now)
    }

    struct Availability: Hashable {
        private let calendar: Calendar
        private var freeWindows: [DateInterval] = []

        init(on day: Date, events: [DayEvent], routineStarts: [Date] = [], calendar: Calendar) {
            self.calendar = calendar
            guard let opening = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                  let closing = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: day),
                  opening < closing else { return }
            let window = DateInterval(start: opening, end: closing)
            let busyEvents = events.filter { !($0.external && $0.isFree == true) }
            let reservations = routineStarts.compactMap { calendar.dateInterval(of: .minute, for: $0) }
                .filter { $0.start < closing && $0.end > opening }
            var start = opening
            for busy in occupiedIntervals(busyEvents, within: window, reserving: reservations) {
                if busy.start > start { freeWindows.append(DateInterval(start: start, end: busy.start)) }
                start = max(start, busy.end)
            }
            if start < closing { freeWindows.append(DateInterval(start: start, end: closing)) }
        }

        func nextBlock(after now: Date) -> DateInterval? {
            let duration = TimeInterval(blockMinutes * 60)
            for window in freeWindows where window.end.timeIntervalSince(now) >= duration {
                let candidate = max(now, window.start)
                guard let minute = calendar.dateInterval(of: .minute, for: candidate) else { continue }
                let start = candidate == minute.start ? candidate : minute.end
                if window.end.timeIntervalSince(start) >= duration {
                    return DateInterval(start: start, duration: duration)
                }
            }
            return nil
        }

        func nextChange(after now: Date) -> Date? {
            // The suggestion is still valid at its exact start, then moves to the next whole minute.
            nextBlock(after: now)?.start.addingTimeInterval(0.001)
        }
    }

    private static func occupiedIntervals(_ events: [DayEvent], within window: DateInterval,
                                          reserving minutes: [DateInterval] = []) -> [DateInterval] {
        let intervals = events.compactMap { event -> DateInterval? in
            let start = max(event.start, window.start)
            let end = min(event.end, window.end)
            return start < end ? DateInterval(start: start, end: end) : nil
        }

        var merged: [DateInterval] = []
        for interval in (intervals + minutes).sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return merged
    }
}
