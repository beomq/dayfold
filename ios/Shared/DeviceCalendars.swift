import CryptoKit
import EventKit
import Foundation

enum DeviceCalendars {
    private static let selectionKey = "selectedDeviceCalendarIdentifiers"

    static var selectedIDs: Set<String> {
        Set(DayStore.defaults?.stringArray(forKey: selectionKey) ?? [])
    }

    @discardableResult
    static func saveSelection(_ identifiers: Set<String>) -> Bool {
        guard let defaults = DayStore.defaults else { return false }
        defaults.set(identifiers.sorted(), forKey: selectionKey)
        return true
    }

    /// Chosen calendars that can't be shown, given those on this device. Without access that is every one of them.
    static func unreachable(_ selected: Set<String>, found: Set<String>?) -> Set<String> {
        selected.subtracting(found ?? [])
    }

    static func events(from start: Date, to end: Date) -> [DayEvent] {
        snapshot(from: start, to: end).events
    }

    struct Snapshot {
        let events: [DayEvent]
        let selected: Set<String>
        let readAll: Bool

        var isComplete: Bool {
            isComplete(for: DeviceCalendars.selectedIDs, hasAccess: EKEventStore.authorizationStatus(for: .event) == .fullAccess)
        }

        func isComplete(for currentIDs: Set<String>, hasAccess: Bool) -> Bool {
            readAll && selected == currentIDs && (selected.isEmpty || hasAccess)
        }
    }

    static func snapshot(from start: Date, to end: Date) -> Snapshot {
        let selected = selectedIDs
        let empty = Snapshot(events: [], selected: selected, readAll: selected.isEmpty)
        guard start < end, !selected.isEmpty,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return empty }
        let store = EKEventStore()
        let calendars = store.calendars(for: .event).filter { selected.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return empty }

        var unique: [String: DayEvent] = [:]
        var cursor = start
        // EventKit limits each predicate to four years. An event may overlap two windows.
        let window: TimeInterval = 3 * 365 * 86400
        while cursor < end {
            let limit = min(cursor.addingTimeInterval(window), end)
            let predicate = store.predicateForEvents(withStart: cursor, end: limit, calendars: calendars)
            for item in store.events(matching: predicate) {
                guard let itemStart = item.startDate, let itemEnd = item.endDate,
                      item.status != .canceled, itemStart < end, itemEnd > start else { continue }
                let id = identifier(for: item)
                unique[id] = DayEvent(id: id, title: item.title?.isEmpty == false ? item.title : "제목 없는 일정",
                                      category: .personal, start: itemStart, end: itemEnd, allDay: item.isAllDay,
                                      location: item.location ?? "", notes: item.notes ?? "", external: true,
                                      isFree: item.availability == .free)
            }
            cursor = limit
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              selectedIDs == selected else { return empty }
        let events = unique.values.sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
        return Snapshot(events: events, selected: selected, readAll: calendars.count == selected.count)
    }

    private static func identifier(for event: EKEvent) -> String {
        // A detached occurrence keeps its original occurrenceDate even if it is rescheduled.
        let anchor: String = event.occurrenceDate.map { String($0.timeIntervalSince1970.bitPattern) } ?? ""
        let components = [event.calendar.calendarIdentifier,
                          event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier,
                          anchor]
        let data = Data(components.joined(separator: "\0").utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "device:" + digest
    }
}
