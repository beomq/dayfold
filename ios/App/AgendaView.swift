import SwiftUI

enum AgendaMode: String, CaseIterable, Identifiable {
    case day, week, month, list
    var id: Self { self }

    var title: String {
        switch self {
        case .day: return "일간"
        case .week: return "주간"
        case .month: return "월간"
        case .list: return "목록"
        }
    }
}

enum AgendaSlot: Identifiable {
    case event(DayEvent)
    case routine(DayRoutine, Date, RoutineCheck?)
    case lesson(LessonPass, LessonSession)
    case reading(ReadingCalendarRow, Date)
    case journal(JournalEntry, Date)

    var id: String {
        switch self {
        case let .event(event): return "event-" + event.id
        case let .routine(routine, _, _): return "routine-" + routine.id.uuidString
        case let .lesson(_, session): return "lesson-" + session.id.uuidString
        case let .reading(row, _): return "reading-" + row.id
        case let .journal(entry, _): return "journal-" + entry.id.uuidString
        }
    }

    var start: Date {
        switch self {
        case let .event(event): return event.start
        case let .routine(_, time, _): return time
        case let .lesson(_, session): return session.date
        case let .reading(_, day), let .journal(_, day): return day
        }
    }

    var allDay: Bool {
        switch self {
        case let .event(event): return event.allDay
        case .reading, .journal: return true
        case .routine, .lesson: return false
        }
    }

    var reservedStart: Date? {
        switch self {
        case let .routine(_, time, check):
            return check == nil || check?.outcome == .completed ? time : nil
        case let .lesson(_, session):
            return session.status == .scheduled || session.status == .attended ? session.date : nil
        case .event, .reading, .journal:
            return nil
        }
    }

    // The calendar supplies consecutive local day starts, including the visible edges of a month grid.
    static func grouped(on days: [Date], routines: RoutineState, passes: [LessonPass],
                        calendar: Calendar) -> [Date: [Self]] {
        guard let firstDay = days.first, let lastDay = days.last,
              let end = calendar.dateInterval(of: .day, for: lastDay)?.end else { return [:] }
        var slots: [Date: [Self]] = [:]
        if !routines.routines.isEmpty {
            for day in days {
                for routine in routines.routines(on: day, calendar: calendar) {
                    guard let minutes = routine.timeMinutes,
                          let start = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0,
                                                    of: day, matchingPolicy: .nextTimePreservingSmallerComponents),
                          calendar.isDate(start, inSameDayAs: day) else { continue }
                    let check = routines.check(routine, on: day, calendar: calendar)
                    slots[day, default: []].append(.routine(routine, start, check))
                }
            }
        }
        for pass in passes {
            for session in pass.sessions where session.status != .cancelled &&
                firstDay <= session.date && session.date < end {
                let day = calendar.startOfDay(for: session.date)
                slots[day, default: []].append(.lesson(pass, session))
            }
        }
        return slots
    }
}

private typealias AgendaSlotsByDay = [Date: [AgendaSlot]]

/// One thing about the day and what can be done about it: an empty day, or a calendar that could not be read.
struct AgendaCard: View {
    struct Action: Identifiable {
        let title: String
        let symbol: String
        var identifier = ""
        let perform: () -> Void
        var id: String { title }
    }

    let symbol: String
    let title: String
    var details: [String] = []
    let actions: [Action]

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.dayfoldAccent)
                .frame(width: 57, height: 57)
                .background(Color.dayfoldAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 17))
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if !details.isEmpty {
                VStack(spacing: 4) {
                    ForEach(details, id: \.self) { Text($0) }
                }
                .font(.subheadline)
                .multilineTextAlignment(.center)
            }
            ForEach(actions) { action in
                Button(action: action.perform) {
                    Label(action.title, systemImage: action.symbol)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .padding(.horizontal, 14)
                }
                .buttonStyle(.bordered)
                .tint(.dayfoldAccent)
                .accessibilityIdentifier(action.identifier)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
    }
}

extension AgendaCard {
    init(_ notice: HomeRefreshState.ReadNotice, onRetry: @escaping (HomeRefreshState.LocalSource) -> Void) {
        self.init(symbol: "exclamationmark.triangle", title: notice.title, details: notice.details,
                  actions: notice.retries.map { source in
            Action(title: "\(source.rawValue) 다시 읽기", symbol: "arrow.clockwise",
                   identifier: source == .events ? "retryLocalEvents" : "retryJournal") { onRetry(source) }
        })
    }
}

struct AgendaView: View {
    let events: [DayEvent]
    @Binding var selectedDay: Date
    let mode: AgendaMode
    @Binding var hiddenCategories: Set<EventCategory>
    let onOpenDay: (Date) -> Void
    let onFilter: () -> Void
    let onPlanDay: (Date) -> Void
    let onRecord: () -> Void
    let onOpen: (DayEvent) -> Void
    let onPlanBlock: (Date, Date) -> Void
    let agendaState: HomeRefreshState.AgendaState
    let missesCalendars: Bool
    /// What to say about unread files, given the period on the screen and whether journal rows are in it.
    let readNotice: (DateInterval, Bool) -> HomeRefreshState.ReadNotice?
    let onRetry: (HomeRefreshState.LocalSource) -> Void
    let onCheckIn: (DayEvent, WorkoutCheckIn) -> Void
    let showsInlineActions: Bool
    var showsDayOverview = true
    var selectedEventID: String? = nil
    let onSearch: () -> Void
    let onSettings: () -> Void
    var journalEntries: [JournalEntry] = []
    var onOpenReadingDay: (Date) -> Void = { _ in }
    var onAddJournal: (JournalKind) -> Void = { _ in }
    var onShowLibraries: () -> Void = {}
    var onOpenJournal: (JournalEntry) -> Void = { _ in }
    var routineState = RoutineState()
    var onAddRoutine: () -> Void = {}
    var onManageRoutines: () -> Void = {}
    var onEditRoutine: (DayRoutine) -> Void = { _ in }
    var onCheckRoutine: (DayRoutine, Date) -> Void = { _, _ in }
    var onRoutineChange: (RoutineState) -> Void = { _ in }
    var onRoutineDraftChange: (Bool) -> Void = { _ in }
    var lessonPasses: [LessonPass] = []
    var onOpenLesson: (LessonPass?) -> Void = { _ in }

    @State private var recordingID: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var calendar: Calendar { agendaCalendar }

    private var visibleEvents: [DayEvent] {
        events.filter { !hiddenCategories.contains($0.category) && $0.end > $0.start }
    }

    private var period: DateInterval {
        let unit: Calendar.Component
        switch mode {
        case .day: unit = .day
        case .week: unit = .weekOfYear
        case .month, .list: unit = .month
        }
        return interval(unit, selectedDay)
    }

    private var weekDays: [Date] {
        agendaWeek(containing: selectedDay, calendar: calendar)
    }

    var body: some View {
        let visible = visibleEvents
        let period = self.period
        let inPeriod = matching(visible, period)
        let linked = journalEntries.reduce(into: [String: [JournalEntry]]()) { result, entry in
            if let id = entry.eventID { result[id, default: []].append(entry) }
        }
        let slots = calendarSlots(in: period, visible: visible)
        let selectedSlots = slots[calendar.startOfDay(for: selectedDay)] ?? []
        let count = slots.filter { $0.key >= period.start && $0.key < period.end }
            .values.reduce(inPeriod.count) { $0 + $1.count }
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                dateCard(visible: visible, slots: slots, count: count)
                let headingKind = mode == .month ? KoreanCalendarDay(selectedDay, calendar: calendar).kind : .ordinary
                let headingLayout = typeSize >= .xxxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                headingLayout {
                    Text(sectionHeading)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(headingKind.ink(onDark: colorScheme == .dark, otherwise: .primary))
                        .accessibilityAddTraits(.isHeader)
                    if typeSize < .xxxLarge { Spacer(minLength: 0) }
                    HStack(spacing: 4) {
                        agendaFilterButton
                        if showsInlineActions {
                            QuickAddMenu(onPlan: { onPlanDay(selectedDay) }, onRecord: onRecord,
                                         onAddJournal: onAddJournal, onAddRoutine: onAddRoutine)
                        }
                    }
                }
                .padding(.bottom, -8)

                // Beside the list the overview of the day stays in every mode.
                let showsOverview = mode == .day || !showsDayOverview
                let showsJournal = count > inPeriod.count || inPeriod.contains { linked[$0.id] != nil } ||
                    showsOverview && (!routineState.routines(on: selectedDay, calendar: calendar).isEmpty ||
                                      JournalEntry.weeklyMoment(in: journalEntries, on: selectedDay, calendar: calendar) != nil)
                if let notice = readNotice(period, showsJournal) {
                    AgendaCard(notice, onRetry: onRetry)
                }
                if missesCalendars {
                    AgendaCard(symbol: "calendar.badge.exclamationmark", title: "선택한 캘린더를 모두 읽지 못했어요",
                               details: ["설정의 아이폰 캘린더 연결에서 접근 권한과 고른 캘린더를 확인해 주세요."],
                               actions: [.init(title: "설정 열기", symbol: "gearshape", identifier: "openCalendarSettings",
                                               perform: onSettings)])
                }
                switch mode {
                case .day, .month:
                    dayAgenda(selectedDay, events: matching(visible, interval(.day, selectedDay)),
                              calendarSlots: selectedSlots, linked: linked)
                case .week:
                    groupedAgenda(weekDays, visible: inPeriod, calendarSlots: slots, linked: linked, unique: false)
                case .list:
                    let count = calendar.range(of: .day, in: .month, for: selectedDay)?.count ?? 31
                    groupedAgenda(days(from: period.start, count: count), visible: inPeriod, calendarSlots: slots,
                                  linked: linked, unique: true)
                }
                if showsDayOverview, agendaState == .loading {
                    Text("일정을 확인하는 중…").font(.footnote).foregroundStyle(.secondary)
                }
                if showsDayOverview, mode == .day {
                    AgendaRoutineSection(state: routineState, day: selectedDay, onAdd: onAddRoutine,
                                         onManage: onManageRoutines, onEdit: onEditRoutine,
                                         onCheck: onCheckRoutine, onChange: onRoutineChange,
                                         onDirtyChange: onRoutineDraftChange)
                    AgendaWeeklyMoment(entries: journalEntries, day: selectedDay, onOpen: onOpenJournal)
                    if agendaState == .complete {
                        DayPlanCard(events: events, selectedDay: selectedDay, onPlanBlock: onPlanBlock,
                                    routineStarts: selectedSlots.compactMap(\.reservedStart))
                    }
                }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .id(mode)
        .accessibilityIdentifier("agendaPane")
        .clipped()
        .background(Color(uiColor: .systemGroupedBackground))
        .sensoryFeedback(.success, trigger: events) { old, new in
            guard let id = recordingID, let before = old.first(where: { $0.id == id }),
                  let after = new.first(where: { $0.id == id }) else { return false }
            return before.checkIn == nil && after.checkIn != nil
        }
    }

    private var sectionHeading: String {
        switch mode {
        case .day: return calendar.isDateInToday(selectedDay) ? "오늘의 일정" : "선택한 날의 일정"
        case .month:
            let date = KoreanCalendarDay(selectedDay, calendar: calendar)
            return [format(selectedDay, "M월 d일") + " 일정", date.holidayName].compactMap { $0 }.joined(separator: " · ")
        case .week: return "주간 일정"
        case .list: return format(selectedDay, "M월") + " 일정 목록"
        }
    }

    private func dateCard(visible: [DayEvent], slots: AgendaSlotsByDay, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    periodHeading.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    dateControls
                }
                VStack(alignment: .leading, spacing: 0) {
                    periodHeading
                    dateControls
                }
            }
            HStack(spacing: 4) {
                Text(periodSummary(count))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: onShowLibraries) {
                    if typeSize.isAccessibilitySize {
                        dateActionIcon("rectangle.stack")
                    } else {
                        Label("기록 목록", systemImage: "rectangle.stack")
                            .font(.footnote.weight(.medium)).frame(minHeight: 44)
                            .fixedSize()
                    }
                }
                .accessibilityLabel("기록 목록")
                .accessibilityIdentifier("journalLibrary-all")
                if showsInlineActions {
                    Button(action: onSearch) {
                        dateActionIcon("magnifyingglass")
                    }
                    .accessibilityLabel("일정과 기록 검색")
                    .accessibilityIdentifier("openSearch")
                    Menu {
                        Button(action: onSettings) { Label("설정", systemImage: "gearshape") }
                            .accessibilityIdentifier("openSettings")
                    } label: {
                        dateActionIcon("ellipsis")
                    }
                    .accessibilityLabel("더보기")
                    .accessibilityIdentifier("agendaMore")
                }
            }
            .foregroundStyle(.secondary)
            if mode != .list {
                Divider().accessibilityHidden(true)
                if typeSize.isAccessibilitySize {
                    ScrollView(.horizontal) {
                        dateGrid(visible: visible, slots: slots).frame(minWidth: 520)
                    }
                } else {
                    dateGrid(visible: visible, slots: slots)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func dateActionIcon(_ symbol: String) -> some View {
        if typeSize.isAccessibilitySize {
            Image(systemName: symbol)
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        } else {
            Image(systemName: symbol).frame(width: 44, height: 44)
        }
    }

    private var periodHeading: some View {
        periodTitle
            .font(mode == .month ? .system(.title, design: .serif, weight: .semibold) : .title3.weight(.bold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("agendaPeriodTitle")
    }

    private func periodSummary(_ count: Int) -> String {
        var parts = [format(selectedDay, "yyyy년")]
        if mode == .day {
            parts.append(format(selectedDay, "EEEE"))
            if let holiday = KoreanCalendarDay(selectedDay, calendar: calendar).holidayName { parts.append(holiday) }
        }
        if agendaState == .complete { parts.append("일정 \(count)개") }
        return parts.joined(separator: " · ")
    }

    private var dateControls: some View {
        HStack(spacing: 0) {
            dateNavigation(-1)
            Button { move(to: Date()) } label: {
                Text("오늘")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.dayfoldAccent)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("오늘로 이동")
            dateNavigation(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .dayfoldGlass(in: Capsule(), tint: .dayfoldGlassTint)
    }

    private var periodTitle: Text {
        switch mode {
        case .day:
            let kind = KoreanCalendarDay(selectedDay, calendar: calendar).kind
            return Text(format(selectedDay, "M월 d일")).foregroundStyle(kind.ink(onDark: colorScheme == .dark, otherwise: .primary))
        case .week:
            guard let first = weekDays.first, let last = weekDays.last else { return Text("") }
            if calendar.isDate(first, equalTo: last, toGranularity: .month) {
                return Text(format(first, "M월 d일") + " – " + format(last, "d일"))
            }
            return Text(format(first, "M.d") + " – " + format(last, "M.d"))
        case .month, .list: return Text(format(selectedDay, "M월"))
        }
    }

    private func dateNavigation(_ direction: Int) -> some View {
        let unit: Calendar.Component = mode == .day ? .day : mode == .week ? .weekOfYear : .month
        let name = mode == .day ? "날" : mode == .week ? "주" : "달"
        return Button {
            if let date = calendar.date(byAdding: unit, value: direction, to: selectedDay) { move(to: date) }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.bold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((direction < 0 ? "이전 " : "다음 ") + name)
    }

    private var agendaFilterButton: some View {
        let total = EventCategory.allCases.count
        let visible = total - hiddenCategories.count
        return Button(action: onFilter) {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                Text("일정 필터")
                Text(hiddenCategories.isEmpty ? "전체" : "\(visible)/\(total)")
                    .font(.caption).monospacedDigit()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(hiddenCategories.isEmpty ? Color.secondary : Color.dayfoldAccent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("일정 필터")
        .accessibilityValue(hiddenCategories.isEmpty ? "전체 표시" : "\(total)개 중 \(visible)개 표시")
        .accessibilityIdentifier("agendaFilter")
    }

    private var calendarDates: [Date] {
        guard mode == .month else { return weekDays }
        let month = interval(.month, selectedDay)
        let first = interval(.weekOfYear, month.start).start
        let end = interval(.weekOfYear, month.end.addingTimeInterval(-1)).end
        return days(from: first, count: calendar.dateComponents([.day], from: first, to: end).day ?? 0)
    }

    private func dateGrid(visible: [DayEvent], slots: AgendaSlotsByDay) -> some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 2), count: 7), spacing: 0) {
            ForEach(symbols.indices, id: \.self) { column in
                CalendarWeekdayLabel(symbol: symbols[column], column: column)
            }
            ForEach(calendarDates, id: \.self) { day in
                let count = matching(visible, interval(.day, day)).count + (slots[day]?.count ?? 0)
                dayButton(day, count: count)
            }
        }
        .padding(.top, 8)
    }

    private func dayButton(_ day: Date, count: Int) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: selectedDay)
        let today = calendar.isDateInToday(day)
        let adjacentMonth = mode == .month && !calendar.isDate(day, equalTo: selectedDay, toGranularity: .month)
        let date = KoreanCalendarDay(day, calendar: calendar)
        return Button {
            if mode == .week {
                onOpenDay(day)
            } else {
                move(to: day)
            }
        } label: {
            CalendarDateCell(number: format(day, "d"), emphasized: selected || today,
                             ink: date.kind.ink(onDark: colorScheme == .dark, otherwise: adjacentMonth ? .secondary : .primary)) {
                Circle().fill(count > 0 ? Color.dayfoldAccent : .clear)
                    .frame(width: 4, height: 4)
            }
            .background(selected ? Color.dayfoldAccent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if selected || today {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.dayfoldAccent.opacity(selected ? 0.8 : 0.35), lineWidth: selected ? 1.5 : 1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(date.spokenDate(day) + (agendaState == .complete ? ", 일정 \(count)개" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("agendaDay-" + DayRoutine.dayKey(day, calendar: calendar))
    }

    @ViewBuilder
    private func groupedAgenda(_ dates: [Date], visible: [DayEvent], calendarSlots: AgendaSlotsByDay,
                               linked: [String: [JournalEntry]], unique: Bool) -> some View {
        if visible.isEmpty && !dates.contains(where: { calendarSlots[$0] != nil }) {
            if agendaState == .complete { emptyState(day: selectedDay) }
        } else {
            LazyVStack(alignment: .leading, spacing: 17) {
                ForEach(dates, id: \.self) { day in
                    let dayEvents = matching(visible, interval(.day, day)).filter { event in
                        !unique || calendar.isDate(max(event.start, period.start), inSameDayAs: day)
                    }
                    let slots = calendarSlots[day] ?? []
                    if !dayEvents.isEmpty || !slots.isEmpty {
                        let date = KoreanCalendarDay(day, calendar: calendar)
                        VStack(alignment: .leading, spacing: 7) {
                            Button {
                                onOpenDay(day)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(date.spokenDate(day)).font(.subheadline.weight(.bold))
                                        .foregroundStyle(date.kind.ink(onDark: colorScheme == .dark, otherwise: .secondary))
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(Color.secondary)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(date.spokenDate(day) + " 일간 보기")
                            dayAgenda(day, events: dayEvents, calendarSlots: slots, linked: linked)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dayAgenda(_ day: Date, events: [DayEvent], calendarSlots: [AgendaSlot],
                           linked: [String: [JournalEntry]]) -> some View {
        let slots = (events.map(AgendaSlot.event) + calendarSlots).sorted { lhs, rhs in
            if lhs.allDay != rhs.allDay { return lhs.allDay }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id < rhs.id
        }
        if slots.isEmpty {
            if agendaState == .complete { emptyState(day: day) }
        } else {
            LazyVStack(spacing: 1) {
                ForEach(slots) { slot in
                    switch slot {
                    case let .event(event):
                        eventButton(event, day: day, linked: linked[event.id] ?? [])
                    case let .routine(routine, time, check):
                        if mode == .day {
                            checkRow(routine, on: day)
                        } else {
                            routineRow(routine, at: time, check: check)
                        }
                    case let .lesson(pass, session):
                        lessonRow(pass, session: session)
                    case let .journal(entry, _):
                        JournalEntryRow(entry: entry, onOpen: onOpenJournal)
                            .padding(.horizontal, 13)
                    case let .reading(row, _):
                        readingRow(row, on: day)
                    }
                    if slot.id != slots.last?.id { Divider().padding(.leading, 61) }
                }
            }
            .padding(.vertical, 3)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
        }
    }

    private func checkRow(_ routine: DayRoutine, on day: Date) -> some View {
        ActivityDayRow(routine: routine, state: routineState, day: day, inLibrary: false,
                       onCheck: { onCheckRoutine(routine, day) }, onEdit: { onEditRoutine(routine) },
                       onChange: onRoutineChange, onDirtyChange: onRoutineDraftChange)
            .padding(.horizontal, 13)
    }

    @ViewBuilder
    private func readingRow(_ row: ReadingCalendarRow, on day: Date) -> some View {
        if mode == .day, let routine = row.routine {
            checkRow(routine, on: day)
        } else if let entry = row.entry, !entry.isPlainReadingMark {
            JournalEntryRow(entry: entry, onOpen: onOpenJournal).padding(.horizontal, 13)
        } else {
            Button { onOpenReadingDay(day) } label: {
                HStack(spacing: 11) {
                    Image(systemName: "book").foregroundStyle(.teal)
                        .frame(width: 35, height: 35)
                        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).font(.headline)
                        Text(row.check?.activityStatusText ?? (row.isRead ? "독서 기록" : "독서 예정"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(13).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("이 날짜의 독서 달력을 엽니다.")
            .accessibilityIdentifier(row.entry.map { "journalEntry-" + $0.id.uuidString } ?? ("agendaReading-" + row.id))
        }
    }

    @ViewBuilder
    private func eventButton(_ event: DayEvent, day: Date, linked: [JournalEntry]) -> some View {
        let dayEntries = linked.filter { calendar.isDate($0.day(in: calendar.timeZone), inSameDayAs: day) }
        let recordSummary = dayEntries.first.map { entry in
            entry.kind.title + " · " + entry.displayTitle + (dayEntries.count > 1 ? " 외 \(dayEntries.count - 1)건" : "")
        }
        Button { onOpen(event) } label: {
            eventRow(event, day: day, recordSummary: recordSummary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([event.title, event.category.label, times(event, day: day), event.location,
                             workoutSummary(event) ?? "", recordSummary ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(event.id == selectedEventID ? .isSelected : [])
        .accessibilityHint("일정 상세 보기")
        .accessibilityIdentifier("agendaEvent-" + event.id)
        if mode == .day, !event.external, event.category == .exercise, event.checkIn == nil,
           calendar.isDate(event.start, inSameDayAs: day) {
            WorkoutCheckInButtons(event: event) { result in
                recordingID = event.id
                onCheckIn(event, result)
            }
        }
    }

    private func routineRow(_ routine: DayRoutine, at time: Date, check: RoutineCheck?) -> some View {
        let clock = format(time, "HH:mm")
        let status = check.map { "반복 루틴 · " + $0.activityStatusText } ?? "반복 루틴"
        let icon: String
        switch check?.outcome {
        case .completed: icon = "checkmark.circle"
        case .skipped: icon = "minus.circle"
        case .deferred: icon = "calendar.badge.clock"
        case nil: icon = "repeat"
        }
        let editable = routine.archivedDay == nil
        let label = HStack(alignment: .top, spacing: 11) {
            Image(systemName: routine.isReading ? "book" : "repeat")
                .font(.body.weight(.semibold))
                .frame(width: 35, height: 35)
                .foregroundStyle(Color.dayfoldAccent)
                .background(Color.dayfoldAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(clock).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                Text(routine.title).font(.headline)
                Label(status, systemImage: icon)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if editable {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(13)
        .contentShape(Rectangle())
        return Group {
            if editable {
                Button { onEditRoutine(routine) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityHint("루틴 편집")
            } else {
                label.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel([routine.title, clock, status].joined(separator: ", "))
        .accessibilityIdentifier("routineSlot-" + routine.id.uuidString + "-" + DayRoutine.dayKey(time, calendar: calendar))
    }

    private func lessonRow(_ pass: LessonPass, session: LessonSession) -> some View {
        Button { onOpenLesson(pass) } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "ticket")
                    .font(.body.weight(.semibold))
                    .frame(width: 35, height: 35)
                    .foregroundStyle(Color.dayfoldAccent)
                    .background(Color.dayfoldAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(format(session.date, "HH:mm")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(pass.title).font(.headline)
                    Text(session.status.lessonTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("레슨 이용권과 수업 내역 열기")
        .accessibilityIdentifier("agendaLesson-" + session.id.uuidString)
    }

    private func eventRow(_ event: DayEvent, day: Date, recordSummary: String?) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: event.category.symbol)
                .font(.body.weight(.semibold))
                .frame(width: 35, height: 35)
                .foregroundStyle(event.category.tint)
                .background(event.category.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(times(event, day: day))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(event.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(([event.category.label, event.location] + (event.external ? ["연결 캘린더"] : []))
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = workoutSummary(event) {
                    Label(summary, systemImage: "figure.run")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(event.category.tint)
                }
                if let recordSummary {
                    Label(recordSummary, systemImage: "book.closed").lineLimit(2)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 1)
            Image(systemName: event.id == selectedEventID ? "checkmark.circle.fill" : "chevron.right")
                .font(.caption.weight(.medium))
                .foregroundStyle(event.id == selectedEventID ? Color.dayfoldAccent : Color(uiColor: .tertiaryLabel))
                .accessibilityHidden(true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(event.id == selectedEventID ? Color.dayfoldAccent.opacity(0.09) : .clear,
                    in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private func workoutSummary(_ event: DayEvent) -> String? {
        guard let record = event.workout else { return nil }
        switch (record.goalMinutes, record.actualMinutes) {
        case let (goal?, actual?):
            return actual >= goal ? "목표 달성 · \(actual)분 운동" : "\(actual)분 운동 · 목표 \(goal)분"
        case let (goal?, nil): return "목표 \(goal)분"
        case let (nil, actual?): return "\(actual)분 운동"
        case (nil, nil): return nil
        }
    }

    private func emptyState(day: Date) -> some View {
        let filtered = !hiddenCategories.isEmpty
        let symbol = filtered ? "line.3.horizontal.decrease.circle" : "calendar.badge.plus"
        return AgendaCard(symbol: symbol, title: filtered ? "표시할 일정이 없어요" : "예정된 일정이 없어요",
                          actions: [.init(title: filtered ? "모든 분류 보기" : "일정 잡기", symbol: symbol) {
            if filtered { hiddenCategories.removeAll() }
            else { onPlanDay(day) }
        }])
    }

    private func move(to date: Date) {
        let changesAccessibleMonth = mode == .month && typeSize.isAccessibilitySize
            && !calendar.isDate(date, equalTo: selectedDay, toGranularity: .month)
        withAnimation(reduceMotion || changesAccessibleMonth ? nil : .easeInOut(duration: 0.15)) { selectedDay = date }
    }

    private func interval(_ component: Calendar.Component, _ date: Date) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 0)
    }

    private func days(from start: Date, count: Int) -> [Date] {
        (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .map { calendar.startOfDay(for: $0) }
    }

    private func calendarSlots(in period: DateInterval, visible: [DayEvent]) -> AgendaSlotsByDay {
        let first = interval(.weekOfYear, period.start).start
        let end = interval(.weekOfYear, period.end.addingTimeInterval(-1)).end
        let count = calendar.dateComponents([.day], from: first, to: end).day ?? 0
        let days = days(from: first, count: count)
        var slots = AgendaSlot.grouped(on: days, routines: routineState, passes: lessonPasses, calendar: calendar)
        let reading = ReadingCalendarData(entries: journalEntries, routines: routineState, calendar: calendar)
        let journals = Dictionary(grouping: journalEntries.filter { $0.kind != .reading }, by: { $0.day(in: calendar.timeZone) })
        for day in days {
            let dayEvents = Set(matching(visible, interval(.day, day)).filter {
                mode != .list || calendar.isDate(max($0.start, period.start), inSameDayAs: day)
            }.map(\.id))
            let readingRows = reading.extraRows(on: day, visibleEventIDs: dayEvents)
            if !readingRows.isEmpty {
                slots[day, default: []].append(contentsOf: readingRows.map { .reading($0, day) })
            }
            for entry in journals[day] ?? [] {
                if let id = entry.eventID, dayEvents.contains(id) { continue }
                slots[day, default: []].append(.journal(entry, day))
            }
        }
        return slots
    }

    private func matching(_ events: [DayEvent], _ period: DateInterval) -> [DayEvent] {
        events.filter { $0.start < period.end && $0.end > period.start }
    }

    private func times(_ event: DayEvent, day: Date) -> String {
        if event.allDay { return "종일" }
        let bounds = interval(.day, day)
        let start = event.start < bounds.start ? "00:00" : format(event.start, "HH:mm")
        let end = event.end >= bounds.end ? "24:00" : format(event.end, "HH:mm")
        return start + " – " + end
    }
}

struct AgendaCategoryFilter: View {
    @Binding var hiddenCategories: Set<EventCategory>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("표시할 일정 분류") {
                    ForEach(EventCategory.allCases) { category in
                        let visible = !hiddenCategories.contains(category)
                        Button {
                            if visible { hiddenCategories.insert(category) }
                            else { hiddenCategories.remove(category) }
                        } label: {
                            HStack {
                                Label {
                                    Text(category.label).foregroundStyle(.primary)
                                } icon: {
                                    Image(systemName: category.symbol).foregroundStyle(category.tint)
                                }
                                Spacer()
                                if visible {
                                    Image(systemName: "checkmark").foregroundStyle(Color.dayfoldAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(category.label)
                        .accessibilityAddTraits(visible ? .isSelected : [])
                        .accessibilityIdentifier("agendaFilter-" + category.rawValue)
                    }
                }
                Button("전체 표시") { hiddenCategories.removeAll() }
                    .disabled(hiddenCategories.isEmpty)
                    .accessibilityIdentifier("agendaFilterReset")
            }
            .navigationTitle("일정 필터")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                        .accessibilityIdentifier("agendaFilterDone")
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

struct QuickAddMenu: View {
    let onPlan: () -> Void
    let onRecord: () -> Void
    var onAddJournal: (JournalKind) -> Void = { _ in }
    var onAddRoutine: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Menu {
            Button(action: onPlan) { Label("일정 잡기", systemImage: "calendar.badge.plus") }
                .accessibilityIdentifier("planEvent")
            Button(action: onRecord) { Label("방금 한 일 기록", systemImage: "square.and.pencil") }
                .accessibilityIdentifier("logRecent")
            Button(action: onAddRoutine) { Label("루틴 등록", systemImage: "repeat") }
                .accessibilityIdentifier("addRoutine")
            Menu {
                JournalKindMenuItems(onAdd: onAddJournal)
            } label: { Label("생활 기록 추가", systemImage: "book.pages") }
            .accessibilityIdentifier("addJournal")
        } label: {
            Image(systemName: "plus")
                .font(.headline.weight(.semibold))
                .frame(width: 32, height: 32)
                .foregroundStyle(colorScheme == .dark ? Color.black : .white)
                .background(Color.dayfoldAccent, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("일정과 기록 추가")
        .accessibilityIdentifier("agenda_add")
    }
}

struct AgendaDayOverview: View {
    let events: [DayEvent]
    let selectedDay: Date
    let agendaState: HomeRefreshState.AgendaState
    let onPlanBlock: (Date, Date) -> Void
    var journalEntries: [JournalEntry] = []
    var onOpenJournal: (JournalEntry) -> Void = { _ in }
    var routineState = RoutineState()
    var onAddRoutine: () -> Void = {}
    var onManageRoutines: () -> Void = {}
    var onEditRoutine: (DayRoutine) -> Void = { _ in }
    var onCheckRoutine: (DayRoutine, Date) -> Void = { _, _ in }
    var onRoutineChange: (RoutineState) -> Void = { _ in }
    var onRoutineDraftChange: (Bool) -> Void = { _ in }
    var lessonPasses: [LessonPass] = []
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let calendar = agendaCalendar
        let date = KoreanCalendarDay(selectedDay, calendar: calendar)
        let day = calendar.startOfDay(for: selectedDay)
        let slots = AgendaSlot.grouped(on: [day], routines: routineState, passes: lessonPasses, calendar: calendar)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(date.spokenDate(selectedDay))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(date.kind.ink(onDark: colorScheme == .dark, otherwise: .secondary))
                    Text("하루 기록")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("dayOverviewTitle")
                }
                AgendaRoutineSection(state: routineState, day: selectedDay, onAdd: onAddRoutine,
                                     onManage: onManageRoutines, onEdit: onEditRoutine,
                                     onCheck: onCheckRoutine, onChange: onRoutineChange,
                                     onDirtyChange: onRoutineDraftChange)
                AgendaWeeklyMoment(entries: journalEntries, day: selectedDay, onOpen: onOpenJournal)
                if agendaState == .complete {
                    DayPlanCard(events: events, selectedDay: selectedDay, onPlanBlock: onPlanBlock,
                                routineStarts: slots[day]?.compactMap(\.reservedStart) ?? [], showsEmptyPastDay: true)
                } else if agendaState == .loading {
                    Text("일정을 확인하는 중…").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 32)
        }
        .accessibilityIdentifier("dayOverviewPane")
        .clipped()
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct AgendaRoutineSection: View {
    let state: RoutineState
    let day: Date
    let onAdd: () -> Void
    let onManage: () -> Void
    let onEdit: (DayRoutine) -> Void
    let onCheck: (DayRoutine, Date) -> Void
    let onChange: (RoutineState) -> Void
    let onDirtyChange: (Bool) -> Void

    var body: some View {
        let routines = state.routines(on: day, calendar: agendaCalendar).filter {
            !$0.isReading && $0.timeMinutes == nil
        }
        if !routines.isEmpty {
            let ids = Set(routines.map(\.id))
            RoutineSection(state: RoutineState(routines: routines, checks: state.checks.filter { ids.contains($0.routineID) }),
                           day: day, onAdd: onAdd, onManage: onManage, onEdit: onEdit,
                           onCheck: { onCheck($0, day) }, onChange: onChange, onDirtyChange: onDirtyChange)
        } else if !state.routines.isEmpty {
            Button(action: onManage) {
                Label("루틴 관리", systemImage: "checklist")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            .accessibilityIdentifier("routineManage")
        }
    }
}

private struct AgendaWeeklyMoment: View {
    let entries: [JournalEntry]
    let day: Date
    let onOpen: (JournalEntry) -> Void

    var body: some View {
        if let entry = JournalEntry.weeklyMoment(in: entries, on: day, calendar: agendaCalendar) {
            Button { onOpen(entry) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "star.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("이번 주 기억할 순간").font(.caption).foregroundStyle(.secondary)
                        Text(entry.displayTitle).font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .padding(12).contentShape(Rectangle())
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("weeklyJournalMoment")
        }
    }
}

private struct DayPlanCard: View {
    let events: [DayEvent]
    let selectedDay: Date
    let onPlanBlock: (Date, Date) -> Void
    let routineStarts: [Date]
    var showsEmptyPastDay = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var clockRevision = 0

    var body: some View {
        let calendar = agendaCalendar
        let totals = DayPlanning.plannedSeconds(on: selectedDay, events: events, calendar: calendar)
        let categories = EventCategory.allCases.filter { (totals[$0] ?? 0) > 0 }
        let today = calendar.startOfDay(for: Date())
        let categoryColumn: GridItem.Size = typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 138)
        return Group {
            if !categories.isEmpty || selectedDay >= today || showsEmptyPastDay {
                VStack(alignment: .leading, spacing: 10) {
                    Text("하루 시간 배분")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if !categories.isEmpty {
                        GeometryReader { geometry in
                            let total = totals.values.reduce(0, +)
                            let width = geometry.size.width.isFinite ? geometry.size.width : 0
                            let available = max(0, width - CGFloat(categories.count - 1) * 2)
                            HStack(spacing: 2) {
                                ForEach(categories) { category in
                                    Rectangle()
                                        .fill(category.tint)
                                        .frame(width: available * CGFloat((totals[category] ?? 0) / total))
                                }
                            }
                        }
                        .frame(height: 6)
                        .clipShape(Capsule())
                        .accessibilityHidden(true)
                        LazyVGrid(columns: [GridItem(categoryColumn, spacing: 8, alignment: .leading)],
                                  alignment: .leading, spacing: 6) {
                            ForEach(categories) { category in
                                HStack(spacing: 5) {
                                    Image(systemName: category.symbol)
                                        .foregroundStyle(category.tint)
                                        .accessibilityHidden(true)
                                    Text(category.label)
                                    Text(plannedTime(totals[category] ?? 0))
                                        .fontWeight(.semibold)
                                        .monospacedDigit()
                                }
                                .font(.caption)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    if categories.isEmpty && selectedDay < today {
                        Text("시간 배분을 표시할 일정이 없어요.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if selectedDay >= today {
                        if !categories.isEmpty { Divider() }
                        let availability = DayPlanning.Availability(on: selectedDay, events: events,
                                                                    routineStarts: routineStarts, calendar: calendar)
                        let schedule = FreeBlockSchedule(availability: availability, active: scenePhase == .active,
                                                         clockRevision: clockRevision)
                        TimelineView(schedule) { context in
                            planBlockAction(availability.nextBlock(after: max(context.date, Date())))
                        }
                        .id(schedule)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            clockRevision += 1
        }
    }

    @ViewBuilder
    private func planBlockAction(_ slot: DateInterval?) -> some View {
        if let slot {
            Button {
                if let current = nextBlock() {
                    onPlanBlock(current.start, current.end)
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "clock.badge.plus")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("빈 \(DayPlanning.blockMinutes)분에 일정 잡기")
                            .font(.subheadline.weight(.semibold))
                        Text(format(slot.start, "HH:mm") + " – " + format(slot.end, "HH:mm"))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.dayfoldAccent)
            .accessibilityHint("오전 9시부터 밤 9시 사이의 첫 빈 시간으로 일정을 작성합니다.")
            .accessibilityIdentifier("planFreeBlock")
        } else {
            Text("오전 9시부터 밤 9시 사이에 남은 25분이 없어요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func nextBlock() -> DateInterval? {
        DayPlanning.nextBlock(on: selectedDay, after: Date(), events: events,
                              routineStarts: routineStarts, calendar: agendaCalendar)
    }

    private func plannedTime(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return "1분 미만" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return "\(minutes)분" }
        return remainder == 0 ? "\(hours)시간" : "\(hours)시간 \(remainder)분"
    }
}

private struct FreeBlockSchedule: TimelineSchedule, Hashable {
    let availability: DayPlanning.Availability
    let active: Bool
    let clockRevision: Int

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
        sequence(first: startDate) { now in active ? availability.nextChange(after: now) : nil }
    }
}

var agendaCalendar: Calendar {
    var value = Calendar(identifier: .gregorian)
    value.locale = Locale(identifier: "ko_KR")
    value.timeZone = .autoupdatingCurrent
    value.firstWeekday = 1
    value.minimumDaysInFirstWeek = 1
    return value
}

func agendaWeek(containing day: Date, calendar: Calendar) -> [Date] {
    let start = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
    return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        .map { calendar.startOfDay(for: $0) }
}

extension KoreanCalendarDay.Kind {
    func ink(onDark: Bool, otherwise ordinary: Color) -> Color {
        switch self {
        case .holiday, .sunday:
            return onDark ? Color(red: 1, green: 0.84, blue: 0.85) : Color(red: 0.62, green: 0.12, blue: 0.20)
        case .saturday:
            return onDark ? Color(red: 0.74, green: 0.90, blue: 1) : Color(red: 0.09, green: 0.28, blue: 0.57)
        case .ordinary:
            return ordinary
        }
    }
}

private extension KoreanCalendarDay {
    func spokenDate(_ date: Date) -> String {
        [format(date, "M월 d일 EEEE"), holidayName].compactMap { $0 }.joined(separator: " · ")
    }
}

private let agendaDateFormats: [String: DateFormatter] = {
    let patterns = ["yyyy년", "M월", "M월 d일", "M.d", "d일", "d", "EEEE", "M월 d일 EEEE", "HH:mm"]
    return Dictionary(uniqueKeysWithValues: patterns.map { pattern in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = pattern
        return (pattern, formatter)
    })
}()

private func format(_ date: Date, _ pattern: String) -> String {
    agendaDateFormats[pattern]?.string(from: date) ?? ""
}
