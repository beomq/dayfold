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
        identifier(calendar: event.calendar.calendarIdentifier, item: itemIdentifier(for: event), occurrence: event.occurrenceDate)
    }

    private static func itemIdentifier(for event: EKEvent) -> String {
        event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier
    }

    static func identifier(calendar: String, item: String, occurrence: Date?) -> String {
        "device:" + digest(calendar: calendar, item: item, occurrence: occurrence).map { String(format: "%02x", $0) }.joined()
    }

    private static func digest(calendar: String, item: String, occurrence: Date?) -> SHA256.Digest {
        let anchor: String = occurrence.map { String($0.timeIntervalSince1970.bitPattern) } ?? ""
        return SHA256.hash(data: Data([calendar, item, anchor].joined(separator: "\0").utf8))
    }

    /// A record that names an iPhone calendar event, and the day it was written for.
    struct RecordLink: Sendable {
        let record: UUID
        let eventID: String
        let day: Date
    }

    /// The identifier changes when an event is moved, and an all-day one when the time zone does.
    /// Finds the records that carry an earlier identifier of this event and have no other event any more.
    static func movedRecords(of event: DayEvent, among links: [RecordLink], calendar: Calendar = .autoupdatingCurrent) -> Set<UUID> {
        guard event.external, !links.isEmpty, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = EKEventStore(), selected = selectedIDs
        let calendars = store.calendars(for: .event).filter { selected.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty,
              let item = store.events(matching: store.predicateForEvents(withStart: event.start, end: event.end, calendars: calendars))
                .first(where: { identifier(for: $0) == event.id }) else { return [] }
        // All occurrences of a series share the item. Only the one on the day of the record can be meant.
        let repeats = item.hasRecurrenceRules || item.isDetached
        let possible = links.filter { !repeats || calendar.isDate($0.day, inSameDayAs: event.start) }
        // An occurrence that was moved on its own has "/RID=" and a number after the identifier of its series.
        let series = itemIdentifier(for: item).components(separatedBy: "/RID=")[0]
        let matching = earlierLinks(possible, calendar: item.calendar.calendarIdentifier, item: series, in: calendar)
        return Set(matching.filter { link in
            // Ask the store that has just found the event. One that iOS refuses to open would find nothing, as if all were gone.
            guard let days = daysAround(link.day, in: calendar) else { return false }
            return !store.events(matching: store.predicateForEvents(withStart: days.start, end: days.end, calendars: calendars))
                .contains { identifier(for: $0) == link.eventID }
        }.map(\.record))
    }

    /// Tries each minute an event could have started from the day before the record to the day after it.
    static func earlierLinks(_ links: [RecordLink], calendar calendarID: String, item: String, in calendar: Calendar) -> [RecordLink] {
        Dictionary(grouping: links) { calendar.startOfDay(for: $0.day) }.flatMap { day, links -> [RecordLink] in
            guard let days = daysAround(day, in: calendar) else { return [] }
            let minutes = stride(from: days.start.timeIntervalSince1970, to: days.end.timeIntervalSince1970, by: 60)
            let known = Set(minutes.map { Data(digest(calendar: calendarID, item: item, occurrence: Date(timeIntervalSince1970: $0))) })
            return links.filter { link in bytes(of: link.eventID).map(known.contains) ?? false }
        }
    }

    private static func daysAround(_ date: Date, in calendar: Calendar) -> DateInterval? {
        let day = calendar.startOfDay(for: date)
        guard let start = calendar.date(byAdding: .day, value: -1, to: day),
              let end = calendar.date(byAdding: .day, value: 2, to: day) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func bytes(of identifier: String) -> Data? {
        let digits = Array(identifier.utf8.dropFirst("device:".utf8.count))
        guard identifier.hasPrefix("device:"), digits.count == 64 else { return nil }
        let values = stride(from: 0, to: 64, by: 2).compactMap { UInt8(String(decoding: digits[$0..<$0 + 2], as: UTF8.self), radix: 16) }
        return values.count == 32 ? Data(values) : nil
    }
}
