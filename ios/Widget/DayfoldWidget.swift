import SwiftUI
import WidgetKit

private enum WidgetLink {
    static let today = URL(string: "dayfold://today")!
    static let add = URL(string: "dayfold://add")!

    static func event(_ event: DayEvent) -> URL {
        var parts = URLComponents()
        parts.scheme = "dayfold"
        parts.host = "event"
        parts.queryItems = [URLQueryItem(name: "id", value: event.id)]
        return parts.url ?? today
    }
}

private struct AgendaEntry: TimelineEntry {
    let date: Date
    let next: DayEvent?
    let today: [DayEvent]
    let hideLockTitles: Bool
    let unavailable: Bool

    init(date: Date, events: [DayEvent], hideLockTitles: Bool, unavailable: Bool = false) {
        self.date = date
        (self.next, self.today) = AgendaLogic.widgetEvents(events, at: date)
        self.hideLockTitles = hideLockTitles
        self.unavailable = unavailable
    }
}

private struct AgendaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgendaEntry {
        example(at: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (AgendaEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            completion(example(at: now))
        } else {
            completion(entries(from: now, snapshotOnly: true)[0])
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AgendaEntry>) -> Void) {
        let now = Date()
        let entries = entries(from: now, snapshotOnly: false)
        let refresh = AgendaLogic.widgetReloadDate(now: now, lastEntry: entries.last!.date,
                                                  hasSelectedCalendars: !DeviceCalendars.selectedIDs.isEmpty,
                                                  unavailable: entries[0].unavailable)
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    private func entries(from now: Date, snapshotOnly: Bool) -> [AgendaEntry] {
        do {
            // A midnight entry can display the next day's 30-day window before a reload.
            let midnight = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: now)!.end
            let until = AgendaLogic.widgetWindowEnd(on: snapshotOnly ? now : midnight)
            let local = try DayStore.load(includingLinkedWorkouts: false).filter { $0.end > now && $0.start < until }
            let events = local + DeviceCalendars.events(from: now, to: until)
            let hideTitles = DayStore.defaults?.object(forKey: "hideLockTitles") as? Bool ?? true
            let dates = snapshotOnly ? [now] : AgendaLogic.timelineDates(events, from: now).filter { $0 <= midnight }
            return (dates.isEmpty ? [now] : dates).map {
                AgendaEntry(date: $0, events: events, hideLockTitles: hideTitles)
            }
        } catch {
            return [AgendaEntry(date: now, events: [], hideLockTitles: true, unavailable: true)]
        }
    }

    private func example(at now: Date) -> AgendaEntry {
        let start = now.addingTimeInterval(900)
        let sample = DayEvent(id: "preview", title: "오후 러닝", category: .exercise,
                              start: start, end: start.addingTimeInterval(3600), allDay: false,
                              location: "한강공원", notes: "", external: false)
        return AgendaEntry(date: now, events: [sample], hideLockTitles: false)
    }
}

private enum WidgetDate {
    static func clock(_ date: Date) -> String {
        let parts = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func day(_ date: Date, relativeTo now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(date, inSameDayAs: now) { return "오늘" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "내일" }
        return date.formatted(.dateTime.month().day().locale(Locale(identifier: "ko_KR")))
    }

    static func when(_ event: DayEvent, now: Date) -> String {
        let anchor = max(now, event.start)
        if event.allDay { return day(anchor, relativeTo: now) + " · 종일" }
        if event.start <= now { return day(event.end, relativeTo: now) + " " + clock(event.end) + "까지" }
        return day(event.start, relativeTo: now) + " " + clock(event.start)
    }

    static func todayRow(_ event: DayEvent, at now: Date) -> String {
        if event.allDay { return "종일" }
        return event.start <= now ? "진행 중" : clock(event.start)
    }
}

private struct AgendaWidgetView: View {
    let entry: AgendaEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                medium.widgetURL(WidgetLink.today)
            case .accessoryRectangular:
                rectangular.widgetURL(singleLink)
            case .accessoryInline:
                inline.widgetURL(singleLink)
            default:
                small.widgetURL(singleLink)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(uiColor: .systemBackground), Color.dayfoldAccent.opacity(0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var singleLink: URL {
        if entry.unavailable { return WidgetLink.today }
        return entry.next.map(WidgetLink.event) ?? WidgetLink.add
    }

    private var currentLabel: String {
        if let event = entry.next, event.start <= entry.date { return "진행 중인 일정" }
        return "다음 일정"
    }

    private var emptyMessage: String {
        entry.unavailable ? "일정을 불러올 수 없어요" : "오늘부터 30일간 일정이 없어요"
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(currentLabel, systemImage: "calendar")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.dayfoldAccent)
                .widgetAccentable()
            Spacer(minLength: 3)
            if let event = entry.next {
                Text(WidgetDate.when(event, now: entry.date))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(event.title)
                    .font(.headline).lineLimit(2).privacySensitive()
                if !event.location.isEmpty {
                    Label(event.location, systemImage: "mappin")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                }
            } else {
                Text(emptyMessage).font(.subheadline.weight(.semibold))
                Text(entry.unavailable ? "앱에서 확인" : "탭하여 일정 추가")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "calendar").foregroundStyle(Color.dayfoldAccent).widgetAccentable()
                Text("오늘의 일정").font(.subheadline.bold())
                Spacer()
                Link(destination: WidgetLink.add) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.dayfoldAccent)
                        .frame(minWidth: 36, minHeight: 32)
                }
                .accessibilityLabel("새 일정 추가")
            }
            if entry.today.isEmpty {
                Spacer(minLength: 0)
                if let next = entry.next {
                    Text("오늘 남은 일정이 없어요").font(.caption).foregroundStyle(.secondary)
                    Link(destination: WidgetLink.event(next)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(WidgetDate.when(next, now: entry.date)).font(.caption.monospacedDigit())
                            Text(next.title).font(.headline).lineLimit(1).privacySensitive()
                        }
                    }
                } else {
                    Text(emptyMessage).font(.subheadline)
                    if entry.unavailable { Text("앱에서 확인").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            } else {
                ForEach(entry.today.prefix(typeSize.isAccessibilitySize ? 1 : 3)) { event in
                    Link(destination: WidgetLink.event(event)) {
                        HStack(spacing: 7) {
                            Capsule().fill(event.category.tint).frame(width: 3, height: 17)
                            Text(WidgetDate.todayRow(event, at: entry.date))
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(event.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                .privacySensitive()
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(currentLabel, systemImage: "calendar").font(.caption.weight(.semibold))
            if let event = entry.next {
                Text(WidgetDate.when(event, now: entry.date)).font(.headline.monospacedDigit())
                if !entry.hideLockTitles {
                    Text(event.title).font(.caption).lineLimit(1).privacySensitive()
                }
            } else {
                Text(emptyMessage).font(.caption)
            }
        }
    }

    @ViewBuilder private var inline: some View {
        if let event = entry.next {
            let when = WidgetDate.when(event, now: entry.date)
            if entry.hideLockTitles {
                Label(when, systemImage: "calendar")
            } else {
                Label(when + " " + event.title, systemImage: "calendar").privacySensitive()
            }
        } else {
            Label(emptyMessage, systemImage: "calendar")
        }
    }
}

@main
struct DayfoldWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayfoldAgenda", provider: AgendaProvider()) { entry in
            AgendaWidgetView(entry: entry)
        }
        .configurationDisplayName("Dayfold 일정")
        .description("다음 일정과 오늘 남은 일정을 확인하고 빠르게 추가하세요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
