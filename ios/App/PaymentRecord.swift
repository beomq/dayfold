import Foundation

/// Metadata for an expense with a known payment time. Older journal entries have only a civil day.
struct PaymentRecord: Codable, Equatable {
    var paidAt: Date
    var fingerprint: String? = nil
    var personalShare: Int? = nil
    var reimbursed = 0
    var suggestionsDismissed = false
    var isHalfSplit: Bool? = nil

    func isValid(for amount: Int) -> Bool {
        let share = personalShare ?? amount
        return paidAt.timeIntervalSinceReferenceDate.isFinite &&
            amount > 0 && (0...amount).contains(share) &&
            (0...(amount - share)).contains(reimbursed) &&
            (fingerprint.map { digest in
                digest.utf8.count == 64 && digest.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
            } ?? true)
    }
}

extension JournalEntry {
    mutating func addPaymentTime() {
        let calendar = Calendar.autoupdatingCurrent
        let clock = calendar.dateComponents([.hour, .minute], from: Date())
        let time = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day) ?? day
        payment = PaymentRecord(paidAt: time, suggestionsDismissed: eventID != nil)
    }

    var personalExpense: Int {
        guard kind == .expense, let amount, amount > 0 else { return 0 }
        return min(amount, max(0, payment?.personalShare ?? amount))
    }

    var outstandingReimbursement: Int {
        guard kind == .expense, let amount, amount > 0 else { return 0 }
        return max(0, amount - personalExpense - max(0, payment?.reimbursed ?? 0))
    }

    /// Both choosing a link and explicitly clearing it are final until the user edits it again.
    mutating func setPaymentEvent(_ event: DayEvent?) {
        eventID = event?.id
        eventTitle = event?.title
        payment?.suggestionsDismissed = true
    }
}

enum PaymentMatching {
    private static let nearbyInterval: TimeInterval = 30 * 60

    static func calendarSearchWindow(around date: Date) -> DateInterval {
        // EventKit filters with strict overlap; include events ending or starting exactly 30 minutes away.
        let padding = nearbyInterval + 1
        return DateInterval(start: date.addingTimeInterval(-padding), end: date.addingTimeInterval(padding))
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "ko_KR"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private struct Candidate {
        let event: DayEvent
        let active: Bool
        let samePlace: Bool
        let distance: TimeInterval
    }

    private static func matches(for entry: JournalEntry, events: [DayEvent]) -> [Candidate] {
        guard entry.kind == .expense, entry.eventID == nil, let payment = entry.payment,
              !payment.suggestionsDismissed else { return [] }
        let merchant = normalized(entry.subject)
        let paidAt = payment.paidAt
        var seen = Set<String>()
        var matching: [Candidate] = []
        for event in events {
            guard !event.allDay, event.start < event.end,
                  event.category == .date || event.category == .personal,
                  !(event.external && event.isFree == true),
                  seen.insert(event.id).inserted else { continue }
            let active = event.start <= paidAt && paidAt < event.end
            let distance = max(0, max(event.start.timeIntervalSince(paidAt), paidAt.timeIntervalSince(event.end)))
            guard distance <= nearbyInterval else { continue }
            let place = normalized(event.location)
            let samePlace = merchant.count >= 2 && place.count >= 2 &&
                (place.contains(merchant) || merchant.contains(place))
            matching.append(Candidate(event: event, active: active, samePlace: samePlace, distance: distance))
        }
        return matching
    }

    static func autoLink(_ entry: JournalEntry, events: [DayEvent]) -> JournalEntry {
        let active = matches(for: entry, events: events).filter(\.active)
        guard active.count == 1, let event = active.first?.event else { return entry }
        var result = entry
        result.eventID = event.id
        result.eventTitle = event.title
        return result
    }

    static func candidates(for entry: JournalEntry, events: [DayEvent]) -> [DayEvent] {
        matches(for: entry, events: events).sorted { lhs, rhs in
            if lhs.active != rhs.active { return lhs.active }
            if lhs.samePlace != rhs.samePlace { return lhs.samePlace }
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            return (lhs.event.start, lhs.event.id) < (rhs.event.start, rhs.event.id)
        }.map(\.event)
    }
}
