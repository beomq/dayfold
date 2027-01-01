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
    /// Everything left today, including the events a widget has no room for.
    let remaining: Int
    let hideLockTitles: Bool
    /// The saved events or a selected calendar could not be read, so a day without events may not be empty.
    let unread: Bool
    var unavailable: Bool { unread && next == nil }

    init(date: Date, events: [DayEvent], hideLockTitles: Bool, unread: Bool = false) {
        self.date = date
        (self.next, self.today) = AgendaLogic.widgetEvents(events, at: date)
        let tomorrow = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: date)!.end
        self.remaining = events.filter { $0.end > date && $0.start < tomorrow }.count
        self.hideLockTitles = hideLockTitles
        self.unread = unread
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
            let device = DeviceCalendars.snapshot(from: now, to: until)
            let events = local + device.events
            let hideTitles = DayStore.defaults?.object(forKey: "hideLockTitles") as? Bool ?? true
            let dates = snapshotOnly ? [now] : AgendaLogic.timelineDates(events, from: now).filter { $0 <= midnight }
            return (dates.isEmpty ? [now] : dates).map {
                AgendaEntry(date: $0, events: events, hideLockTitles: hideTitles, unread: !device.isComplete)
            }
        } catch {
            return [AgendaEntry(date: now, events: [], hideLockTitles: true, unread: true)]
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
        let (day, time) = parts(event, now: now)
        return day + (event.allDay ? " · " : " ") + time
    }

    /// Leaves out "오늘", for the medium widget and for text too large to keep it.
    static func brief(_ event: DayEvent, now: Date) -> String {
        let (day, time) = parts(event, now: now)
        return day == "오늘" ? time : when(event, now: now)
    }

    static func status(_ event: DayEvent, now: Date) -> String {
        (event.start <= now && !event.allDay ? "진행 중 · " : "") + brief(event, now: now)
    }

    private static func parts(_ event: DayEvent, now: Date) -> (day: String, time: String) {
        if event.allDay { return (day(max(now, event.start), relativeTo: now), "종일") }
        if event.start <= now { return (day(event.end, relativeTo: now), clock(event.end) + "까지") }
        return (day(event.start, relativeTo: now), clock(event.start))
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
        Group {
            if let event = entry.next {
                // The time and the title stay; larger text gives up the heading first, then the place.
                ViewThatFits(in: .vertical) {
                    smallEvent(event, heading: true, place: true)
                    smallEvent(event, heading: false, place: true)
                    smallEvent(event, heading: false, place: false)
                }
            } else {
                ViewThatFits(in: .vertical) {
                    smallEmpty(heading: true)
                    smallEmpty(heading: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var smallHeading: some View {
        Label(currentLabel, systemImage: "calendar")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.dayfoldAccent)
            .widgetAccentable()
            .padding(.bottom, 4)
    }

    private func smallEvent(_ event: DayEvent, heading: Bool, place: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if heading { smallHeading }
            Text(heading ? WidgetDate.when(event, now: entry.date) : WidgetDate.brief(event, now: entry.date))
                .font(.caption.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.76))
                .lineLimit(1).minimumScaleFactor(0.4).layoutPriority(1)
            Text(event.title)
                .font(.headline).lineLimit(2).minimumScaleFactor(heading ? 1 : 0.5)
                .truncationMode(.middle).privacySensitive()
            if place && !event.location.isEmpty {
                Label(event.location, systemImage: "mappin")
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.76))
                    .lineLimit(1).truncationMode(.middle).privacySensitive()
            }
        }
    }

    private func smallEmpty(heading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if heading { smallHeading }
            Text(emptyMessage).font(.subheadline.weight(.semibold)).minimumScaleFactor(heading ? 1 : 0.4)
            Text(entry.unavailable ? "앱에서 확인" : "탭하여 일정 추가")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.4).layoutPriority(1)
        }
    }

    private var medium: some View {
        Group {
            if typeSize.isAccessibilitySize {
                mediumLargeText
            } else {
                // Short widgets and the largest standard text drop the heading to keep every link 44pt tall.
                ViewThatFits(in: .vertical) {
                    mediumAgenda(heading: true)
                    mediumAgenda(heading: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumAgenda(heading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if heading {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").foregroundStyle(Color.dayfoldAccent).widgetAccentable()
                    Text("오늘의 일정").font(.subheadline.bold())
                }
            }
            if !entry.today.isEmpty {
                // Each row takes only the height it needs, so a short title leaves its room to a long one.
                let first = entry.today.count == 3 ? 2 : 1
                HStack(alignment: .top, spacing: 8) {
                    ForEach(entry.today.prefix(first)) { eventLink($0) }
                }
                HStack(alignment: .top, spacing: 8) {
                    ForEach(entry.today.dropFirst(first)) { eventLink($0) }
                    HStack(spacing: 8) {
                        hiddenCount(showing: 3)
                        Spacer(minLength: 0)
                        addLink
                    }
                }
            } else if let next = entry.next {
                HStack(spacing: 8) {
                    Text(entry.unread ? "일부 캘린더를 읽지 못했어요" : "오늘 남은 일정이 없어요")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    addLink
                }
                eventLink(next)
            } else {
                mediumEmpty
            }
        }
    }

    private var mediumLargeText: some View {
        Group {
            if let event = entry.today.first ?? entry.next {
                HStack(spacing: 8) {
                    eventLink(event)
                    VStack(alignment: .trailing, spacing: 0) {
                        hiddenCount(showing: 1).lineLimit(1).minimumScaleFactor(0.4)
                        Spacer(minLength: 0)
                        addLink
                    }
                    .frame(width: 64)
                }
            } else {
                mediumEmpty.minimumScaleFactor(0.4)
            }
        }
    }

    private var mediumEmpty: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(emptyMessage).font(.subheadline)
                if entry.unavailable { Text("앱에서 확인").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            addLink
        }
    }

    /// Larger text may shrink to keep two lines of a title. The default size and smaller never do.
    private var titleScale: CGFloat {
        if typeSize.isAccessibilitySize { return 0.5 }
        if typeSize > .xLarge { return 0.6 }
        return typeSize == .xLarge ? 0.85 : 1
    }

    private func eventLink(_ event: DayEvent) -> some View {
        Link(destination: WidgetLink.event(event)) {
            VStack(alignment: .leading, spacing: 1) {
                ViewThatFits(in: .horizontal) {
                    Text(WidgetDate.status(event, now: entry.date))
                    Text(WidgetDate.brief(event, now: entry.date)).minimumScaleFactor(0.5)
                }
                .font(.caption.weight(event.start <= entry.date ? .semibold : .medium).monospacedDigit())
                .lineLimit(1).layoutPriority(1)
                ShrinkOnlyWhenShort {
                    Text(event.title)
                        .font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(titleScale)
                        .truncationMode(.middle).privacySensitive()
                }
            }
            // A link centers the second line of a title by default.
            .multilineTextAlignment(.leading)
            // Color.primary is the label color; the .primary style would keep the link's blue.
            .foregroundStyle(Color.primary)
            .padding(.leading, 10)
            .background(alignment: .leading) { Capsule().fill(event.category.tint).frame(width: 3) }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .contentShape(Rectangle())
        }
    }

    private var addLink: some View {
        Link(destination: WidgetLink.add) {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.dayfoldAccent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("새 일정 추가")
    }

    @ViewBuilder private func hiddenCount(showing shown: Int) -> some View {
        if entry.remaining > shown {
            Text("외 \(entry.remaining - shown)건").font(.caption).foregroundStyle(Color.primary)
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

/// Asks for a tenth of a point more than a title needs. Stacks divide their height in fractions, and a title that is
/// offered a hair less than its own height is drawn a step smaller even though the widget has room to spare.
private struct ShrinkOnlyWhenShort: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        return CGSize(width: size.width, height: min(size.height + 0.1, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

@main
struct DayfoldWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayfoldAgenda", provider: AgendaProvider()) { entry in
            AgendaWidgetView(entry: entry)
        }
        .configurationDisplayName("Dayfold 일정")
        .description("작게는 다음 일정 하나를, 중간 크기에서는 남은 일정과 추가 버튼을 보여요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
