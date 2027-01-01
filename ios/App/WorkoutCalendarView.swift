import SwiftUI

/// What was done and what is planned on a day. An attended lesson is never counted as a workout.
func workoutDayStatus(count: Int, lessons: Int, scheduledLessons: Int, planned: Bool) -> String {
    let parts: [String?] = [count > 0 ? "운동 \(count)회" : nil,
                            lessons > 0 ? "레슨 출석 \(lessons)회" : nil,
                            scheduledLessons > 0 ? "레슨 \(scheduledLessons)회 예정" : nil,
                            planned ? "운동 예정" : nil]
    let status = parts.compactMap { $0 }.joined(separator: ", ")
    return status.isEmpty ? "운동 기록 없음" : status
}

/// What the month writes on a day with an attended lesson. The grid draws a bare dot when a label is wider than
/// the day, so a larger text size gets a shorter mark. A workout always keeps its check.
func workoutMonthMark(hasWorkout: Bool, planned: Bool, typeSize: DynamicTypeSize) -> String {
    if hasWorkout { return typeSize <= .xLarge ? "✓ 출석" : "✓" }
    if typeSize <= .xLarge { return planned ? "출석 ○" : "출석" }
    return typeSize <= .accessibility1 ? "출석" : "출"
}

func workoutRecentScope(kind: String?, matching: Int, shown: Int) -> String {
    "\(kind ?? "전체") \(matching)건" + (matching > shown ? " 중 최근 \(shown)건" : "")
}

struct WorkoutCalendarView: View {
    let events: [DayEvent]
    let passes: [LessonPass]
    @Binding var day: Date
    let onAdd: () -> Void
    let onOpen: (DayEvent) -> Void
    let onImport: () -> Void
    let onLessons: () -> Void
    let onOpenLesson: (UUID) -> Void
    var isWide = false

    @State private var sheet: Sheet?
    @State private var pendingEditID: String?
    @State private var kind: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Sheet: Identifiable {
        // The start leads back to the workout's own day if the workout itself is gone.
        case detail(String, start: Date), weekly
        var id: String {
            switch self {
            case .detail(let id, _): "workout-" + id
            case .weekly: "weekly"
            }
        }
    }

    private var calendar: Calendar { agendaCalendar }
    private let accent = Color.teal

    var body: some View {
        let exercisePasses = passes.filter(\.isWorkoutPass)
        let dates = lessonDates(exercisePasses)
        let insights = WorkoutInsights(events: events, calendar: calendar, attendedLessons: dates.attended)
        let month = insights.month(containing: day)
        let wide = isWide && !typeSize.isAccessibilitySize
        let week = WorkoutWeekCard(insights: insights, calendar: calendar, scheduledLessons: dates.scheduled,
                                   day: $day) { sheet = .weekly }
        let grid = RoleMonthGrid(day: $day, accent: accent,
                                 completed: insights.dayCounts.merging(dates.attended) { max($0, $1) },
                                 planned: insights.plannedDays.union(dates.scheduled.keys),
                                 annotations: lessonAnnotations(insights, scheduled: dates.scheduled),
                                 completionSymbol: "checkmark")
        let days = "\(calendar.component(.month, from: day))월 전체 운동 \(month.days)일"
        let separator = typeSize.isAccessibilitySize ? "\n" : " · "
        let duration = month.seconds > 0 ? separator + workoutTimeText(month.seconds) : ""
        let totals = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "chart.bar.fill").foregroundStyle(accent).accessibilityHidden(true)
            Text(verbatim: days + duration)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("workoutMonthSummary")
        }
        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
        let details = VStack(alignment: .leading, spacing: 16) {
            dayPanel(insights, passes: exercisePasses)
            actionPanel
            if !insights.recordedEvents.isEmpty { recentPanel(insights) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)

        Group {
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        week
                        VStack(alignment: .leading, spacing: 8) {
                            grid
                            totals
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    details
                }
            } else {
                // The grid's height changes as its rows appear. Lay the totals and the day out together.
                VStack(alignment: .leading, spacing: 8) {
                    week.padding(.bottom, 16)
                    grid
                    VStack(alignment: .leading, spacing: 24) {
                        totals
                        details
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workoutCalendar")
        .sheet(item: $sheet, onDismiss: {
            if let id = pendingEditID {
                pendingEditID = nil
                if let event = events.first(where: { $0.id == id }) { onOpen(event) }
            }
        }) { destination in
            switch destination {
            case .detail(let id, let start):
                if let event = events.first(where: { $0.id == id }) {
                    WorkoutCalendarDetail(event: event) {
                        pendingEditID = id
                        sheet = nil
                    }
                } else {
                    WorkoutMissingDetail {
                        day = calendar.startOfDay(for: start)
                        sheet = nil
                    }
                }
            case .weekly:
                WorkoutWeekReport(insights: insights, selectedDay: day, calendar: calendar) { event in
                    sheet = .detail(event.id, start: event.start)
                }
            }
        }
    }

    private func lessonDates(_ passes: [LessonPass]) -> (attended: [Date: Int], scheduled: [Date: Int]) {
        var attended: [Date: Int] = [:]
        var scheduled: [Date: Int] = [:]
        for pass in passes {
            for session in pass.sessions {
                let start = calendar.startOfDay(for: session.date)
                switch session.status {
                case .attended: attended[start, default: 0] += 1
                case .scheduled: scheduled[start, default: 0] += 1
                case .cancelled, .chargedAbsence: break
                }
            }
        }
        return (attended, scheduled)
    }

    /// The month shows a word on days with an attended lesson, because a check alone reads as a workout.
    private func lessonAnnotations(_ insights: WorkoutInsights, scheduled: [Date: Int]) -> [Date: RoleDayAnnotation] {
        var annotations: [Date: RoleDayAnnotation] = [:]
        for (date, lessons) in insights.lessonAttendance {
            let count = insights.dayCounts[date] ?? 0
            let lessonPlans = scheduled[date] ?? 0
            let planned = insights.plannedDays.contains(date)
            let label = workoutMonthMark(hasWorkout: count > 0, planned: planned || lessonPlans > 0, typeSize: typeSize)
            annotations[date] = RoleDayAnnotation(label: label, accessibilityValue:
                workoutDayStatus(count: count, lessons: lessons, scheduledLessons: lessonPlans, planned: planned))
        }
        return annotations
    }

    private func dayPanel(_ insights: WorkoutInsights, passes: [LessonPass]) -> some View {
        let workouts = insights.events(on: day)
        let lessons = passes.flatMap { pass in
            pass.sessions.filter {
                calendar.isDate($0.date, inSameDayAs: day) && $0.status != .cancelled
            }.map { (pass, $0) }
        }.sorted { $0.1.date < $1.1.date }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(day, format: .dateTime.locale(workoutLocale).month().day().weekday())
                    .font(.headline)
                    .accessibilityIdentifier("workoutDayTitle")
                Spacer()
                Button(action: onAdd) {
                    Label("운동 기록", systemImage: "plus").font(.subheadline.bold())
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("workoutCalendarAdd")
            }
            if workouts.isEmpty && lessons.isEmpty {
                Text("이날 등록한 운동이 없어요.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(workouts) { event in
                workoutRow(event, showDate: false)
            }
            ForEach(lessons, id: \.1.id) { pass, session in
                Button { onOpenLesson(pass.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "ticket").foregroundStyle(accent).frame(width: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pass.title).font(.subheadline.weight(.semibold))
                            Text(session.date.formatted(.dateTime.locale(workoutLocale).hour().minute())
                                 + " · " + session.status.lessonTitle + " · \(pass.remaining)회 남음")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workoutLesson-" + session.id.uuidString)
            }
        }
        .workoutPanel()
    }

    private var actionPanel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { actionLinks }.fixedSize()
            VStack(alignment: .leading, spacing: 0) { actionLinks }
        }
        .font(.subheadline.weight(.medium))
    }

    @ViewBuilder private var actionLinks: some View {
        Button(action: onImport) { Label("건강에서 가져오기", systemImage: "heart.text.square").frame(minHeight: 44) }
            .accessibilityIdentifier("workoutCalendarImport")
        Button(action: onLessons) { Label("레슨 이용권", systemImage: "ticket").frame(minHeight: 44) }
            .accessibilityIdentifier("workoutCalendarLessons")
    }

    private func recentPanel(_ insights: WorkoutInsights) -> some View {
        let types = Set(insights.recordedEvents.map(WorkoutInsights.kind(of:))).sorted()
        let activeKind = kind.flatMap { types.contains($0) ? $0 : nil }
        let matching = insights.recordedEvents.filter { activeKind == nil || WorkoutInsights.kind(of: $0) == activeKind }
        let shown = matching.prefix(5)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("최근 운동").font(.headline)
                Text(workoutRecentScope(kind: activeKind, matching: matching.count, shown: shown.count))
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityIdentifier("workoutRecentScope")
            }
            if types.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        typeButton(nil, selected: activeKind)
                        ForEach(types, id: \.self) { typeButton($0, selected: activeKind) }
                    }
                }
                .scrollIndicators(.hidden)
            }
            ForEach(shown) { workoutRow($0, showDate: true) }
        }
        .workoutPanel()
    }

    private func typeButton(_ name: String?, selected: String?) -> some View {
        Button { kind = name } label: {
            Text(name ?? "전체").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 7)
                .background((name == selected ? accent : .secondary).opacity(0.13), in: Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(name == selected ? .isSelected : [])
        .accessibilityIdentifier("workoutKind-" + (name ?? "all"))
    }

    private func workoutRow(_ event: DayEvent, showDate: Bool) -> some View {
        Button { sheet = .detail(event.id, start: event.start) } label: {
            HStack(spacing: 10) {
                Image(systemName: workoutSymbol(WorkoutInsights.kind(of: event)))
                    .font(.body.weight(.medium)).foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    let date = showDate ? event.start.formatted(.dateTime.locale(workoutLocale).month().day()) : nil
                    Text([date, workoutStatus(event), WorkoutInsights.duration(of: event).map { workoutTimeText($0) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier((showDate ? "workoutRecentRow-" : "workoutCalendarRow-") + event.id)
    }
}

/// Its height is the same for every week. Choosing a day in the month below changes the week shown here, and a
/// taller card would push the chosen day away from the finger, off the screen at the largest text sizes.
/// Nothing is shortened for that: every week leaves room for the longest text of any week.
struct WorkoutWeekCard: View {
    let insights: WorkoutInsights
    let calendar: Calendar
    let scheduledLessons: [Date: Int]
    var now = Date.now
    @Binding var day: Date
    let onReview: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var dateCircle: CGFloat = 27

    var body: some View {
        let week = insights.week(containing: day)
        let weeks = insights.recordedWeeks
        let range = workoutRangeText(week.interval, calendar: calendar)
        let streak = insights.streak(through: day)
        let onMonday = calendar.isDate(day, inSameDayAs: now) && calendar.component(.weekday, from: day) == 2
        let large = typeSize.isAccessibilitySize
        let heading = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let metrics = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 13) {
            heading {
                VStack(alignment: .leading, spacing: 3) {
                    Label("주간 전체 운동", systemImage: "figure.run").font(.subheadline.weight(.semibold))
                    // The one week that crosses the year is the longest.
                    steady(range, longest: ["00월 00일 – 00월 00일", "0000년 00월 00일 – 0000년 0월 0일"]) { text in
                        // One line, or one for each date. Only where a date is wider than the card does it break inside.
                        ViewThatFits(in: .horizontal) {
                            rangeLine(text, dash: "\u{00A0}– ")
                            rangeLine(text, dash: "\u{00A0}–\n")
                            rangeLine(text, dash: "\u{00A0}– ")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onReview) {
                    steady(onMonday ? "지난주 결산" : "주간 결산", longest: ["지난주 결산"], alignment: large ? .leading : .trailing) { text in
                        HStack(spacing: 4) {
                            Text(text)
                            Image(systemName: "chevron.right").font(.caption2.bold())
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: !large, vertical: false)
                .accessibilityIdentifier("workoutWeeklyReview")
            }
            .fixedSize(horizontal: false, vertical: true)
            metrics {
                weekMetric(week.attendedLessons > 0 ? "운동 기록" : "운동 횟수", "\(week.count)회",
                           longest: weeks.map { "\($0.count)회" }, id: "workoutWeekCount")
                    .fixedSize(horizontal: !large, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // The time is the longest value, so it takes what the other two leave before it uses a second line.
                weekMetric("운동 시간", week.durationText, longest: weeks.map(\.durationText), id: "workoutWeekTime")
                    .layoutPriority(1)
                weekMetric("연속 기록", "\(streak)주", longest: ["\(weeks.count)주"], id: "workoutStreak")
                    .fixedSize(horizontal: !large, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            // A pass may hold used lessons without a date, so a week without a dated one keeps the room and says nothing.
            let lessons = weeks.map(\.attendedLessons).filter { $0 > 0 }
            if !lessons.isEmpty {
                steady(week.attendedLessons > 0 ? "레슨 출석 \(week.attendedLessons)회" : nil,
                       longest: lessons.map { "레슨 출석 \($0)회" }) { text in
                    Label(workoutUnbroken(text), systemImage: "ticket")
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel(text)
                }
            }
            weekDays(start: week.interval.start)
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.08, green: 0.23, blue: 0.22),
                                            Color(red: 0.07, green: 0.16, blue: 0.21)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
    }

    /// Leaves room for the longest text of any week behind the one shown. VoiceOver and touch never meet that room.
    private func steady<Content: View>(_ text: String?, longest: [String], alignment: HorizontalAlignment = .leading,
                                       @ViewBuilder content: @escaping (String) -> Content) -> some View {
        // Digits are equally wide, so texts that differ only in their digits need the same room.
        let shapes = Set(longest.map { String($0.map { $0.isNumber ? "0" : $0 }) }).sorted()
        return ZStack(alignment: Alignment(horizontal: alignment, vertical: .top)) {
            ForEach(shapes, id: \.self) { content($0) }
                .hidden().accessibilityHidden(true)
            if let text { content(text) }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }

    private func rangeLine(_ range: String, dash: String) -> some View {
        Text(workoutUnbroken(range.replacingOccurrences(of: " – ", with: dash)))
            .font(.caption).foregroundStyle(.white.opacity(0.85))
            .accessibilityLabel(range)
            .accessibilityIdentifier("workoutWeekRange")
    }

    private func weekMetric(_ label: String, _ value: String, longest: [String], id: String) -> some View {
        steady(value, longest: longest) { text in
            VStack(alignment: .leading, spacing: 3) {
                Text(workoutUnbroken(text)).font(.title3.bold())
                Text(label).font(.caption).foregroundStyle(.white.opacity(0.79))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    /// Where seven days do not fit side by side, the row scrolls to the selected day.
    private func weekDays(start: Date) -> some View {
        ViewThatFits(in: .horizontal) {
            dayRow(start: start, minWidth: typeSize.isAccessibilitySize ? dateCircle + 8 : nil)
            ScrollViewReader { proxy in
                // Wide enough to tap, and to keep the ring of the first and the last day inside the scrolling edge.
                ScrollView(.horizontal) { dayRow(start: start, minWidth: max(44, dateCircle + 8)) }
                    .onChange(of: day, initial: true) { _, day in
                        proxy.scrollTo(calendar.startOfDay(for: day), anchor: .center)
                    }
            }
        }
    }

    private func dayRow(start: Date, minWidth: CGFloat?) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: start) {
                    weekDay(date, minWidth: minWidth, count: insights.dayCounts[date] ?? 0,
                            lessons: insights.lessonAttendance[date] ?? 0, scheduledLessons: scheduledLessons[date] ?? 0,
                            planned: insights.plannedDays.contains(date))
                        .id(date)
                }
            }
        }
    }

    private func weekDay(_ date: Date, minWidth: CGFloat?, count: Int, lessons: Int, scheduledLessons: Int,
                         planned: Bool) -> some View {
        let active = count > 0 || lessons > 0
        let selected = calendar.isDate(date, inSameDayAs: day)
        let name = date.formatted(.dateTime.locale(workoutLocale).weekday(.narrow))
        return Button { day = date } label: {
            VStack(spacing: 3) {
                Text(name).font(.caption2).foregroundStyle(.white.opacity(0.85))
                Text(String(calendar.component(.day, from: date)))
                    .font(.caption.weight(active ? .bold : .regular)).monospacedDigit()
                    .foregroundStyle(active ? Color.black : Color.white)
                    .lineLimit(1)
                    .frame(width: dateCircle, height: dateCircle)
                    .background(active ? Color(red: 0.56, green: 0.91, blue: 0.76) : Color.white.opacity(0.11), in: Circle())
                    .padding(2)
                    .overlay { if selected { Circle().stroke(.white, lineWidth: 1.5) } }
                ZStack {
                    // Every day keeps the height of the tallest mark.
                    ZStack {
                        Image(systemName: "checkmark")
                        Image(systemName: "ticket")
                        Image(systemName: "circle")
                    }
                    .hidden()
                    HStack(spacing: 2) {
                        if count > 0 { Image(systemName: "checkmark") }
                        if lessons > 0 { Image(systemName: "ticket") }
                        if scheduledLessons > 0 || planned { Image(systemName: "circle") }
                    }
                }
                .font(.caption2.bold())
            }
            .frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.locale(workoutLocale).month().day().weekday()))
        .accessibilityValue(workoutDayStatus(count: count, lessons: lessons, scheduledLessons: scheduledLessons, planned: planned))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workoutWeekDay-" + DayRoutine.dayKey(date, calendar: calendar))
    }
}

private extension View {
    func workoutPanel() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.12)))
    }
}
