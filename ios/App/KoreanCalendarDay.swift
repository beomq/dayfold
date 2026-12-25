import Foundation

struct KoreanCalendarDay {
    enum Kind {
        case ordinary, sunday, saturday, holiday
    }

    let kind: Kind
    let holidayName: String?

    init(_ date: Date, calendar: Calendar) {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let parts = civil.dateComponents([.year, .month, .day, .weekday], from: date)
        let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        holidayName = Self.holidays[key]
        if holidayName != nil {
            kind = .holiday
        } else {
            switch parts.weekday {
            case 1: kind = .sunday
            case 7: kind = .saturday
            default: kind = .ordinary
            }
        }
    }

    private static let holidays: [String: String] = {
        guard let url = Bundle.main.url(forResource: "korean-holidays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let holidays = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return holidays
    }()
}
