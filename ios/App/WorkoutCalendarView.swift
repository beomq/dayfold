import SwiftUI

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
        case detail(String), weekly
        var id: String {
            switch self {
            case .detail(let id): "workout-" + id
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
        let week = insights.week(containing: day)
        let month = insights.month(containing: day)
        let wide = isWide && !typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 16))

        layout {
            VStack(alignment: .leading, spacing: 16) {
                weekCard(insights, week: week)
                VStack(alignment: .leading, spacing: 8) {
                    RoleMonthGrid(day: $day, accent: accent,
                                  completed: insights.dayCounts.merging(dates.attended) { max($0, $1) },
                                  planned: insights.plannedDays.union(dates.scheduled),
                                  completionSymbol: "checkmark")
                    HStack(spacing: 6) {
                        Image(systemName: "chart.bar.fill").foregroundStyle(accent)
                        Text("\(calendar.component(.month, from: day))월 운동 \(month.days)일")
                        if month.seconds > 0 { Text("· " + workoutTimeText(month.seconds)) }
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 16) {
                dayPanel(insights, passes: exercisePasses)
                actionPanel
                if !insights.recordedEvents.isEmpty { recentPanel(insights) }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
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
            case .detail(let id):
                if let event = events.first(where: { $0.id == id }) {
                    WorkoutCalendarDetail(event: event) {
                        pendingEditID = id
                        sheet = nil
                    }
                } else {
                    ContentUnavailableView("운동 기록을 찾을 수 없어요", systemImage: "figure.run")
                }
            case .weekly:
                WorkoutWeekReport(insights: insights, selectedDay: day, calendar: calendar) { event in
                    sheet = .detail(event.id)
                }
            }
        }
    }

    private func lessonDates(_ passes: [LessonPass]) -> (attended: [Date: Int], scheduled: Set<Date>) {
        var attended: [Date: Int] = [:]
        var scheduled: Set<Date> = []
        for pass in passes {
            for session in pass.sessions {
                let start = calendar.startOfDay(for: session.date)
                switch session.status {
                case .attended: attended[start, default: 0] += 1
                case .scheduled: scheduled.insert(start)
                case .cancelled, .chargedAbsence: break
                }
            }
        }
        return (attended, scheduled)
    }

    private func weekCard(_ insights: WorkoutInsights, week: WorkoutPeriodSummary) -> some View {
        let streak = insights.streak(through: day)
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("주간 운동", systemImage: "figure.run").font(.subheadline.weight(.semibold))
                Spacer()
                Button { sheet = .weekly } label: {
                    HStack(spacing: 4) {
                        if calendar.isDateInToday(day), calendar.component(.weekday, from: day) == 2 {
                            Text("지난주 결산")
                        } else {
                            Text("주간 결산")
                        }
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(.white.opacity(0.12), in: Capsule())
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workoutWeeklyReview")
            }
            HStack(alignment: .top, spacing: 12) {
                weekMetric(week.attendedLessons > 0 ? "운동 기록" : "운동 횟수", "\(week.count)회", id: "workoutWeekCount")
                weekMetric("운동 시간", week.durationText, id: "workoutWeekTime")
                weekMetric("연속 기록", "\(streak)주", id: "workoutStreak")
            }
            .fixedSize(horizontal: false, vertical: true)
            if week.attendedLessons > 0 {
                Label("레슨 출석 \(week.attendedLessons)회", systemImage: "ticket")
                    .font(.caption.weight(.semibold))
            }
            HStack(spacing: 2) {
                ForEach(0..<7) { offset in
                    if let date = calendar.date(byAdding: .day, value: offset, to: week.interval.start) {
                        weekDay(date, count: insights.dayCounts[date] ?? 0, lessons: insights.lessonAttendance[date] ?? 0)
                    }
                }
            }
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.08, green: 0.23, blue: 0.22),
                                            Color(red: 0.07, green: 0.16, blue: 0.21)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private func weekMetric(_ label: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.79))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    private func weekDay(_ date: Date, count: Int, lessons: Int) -> some View {
        let active = count > 0 || lessons > 0
        let selected = calendar.isDate(date, inSameDayAs: day)
        let name = date.formatted(.dateTime.locale(workoutLocale).weekday(.narrow))
        return Button { day = date } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(active ? Color(red: 0.56, green: 0.91, blue: 0.76) : .white.opacity(0.11))
                    if active {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black)
                    } else {
                        Text(String(calendar.component(.day, from: date)))
                            .font(.caption.monospacedDigit()).foregroundStyle(.white)
                    }
                }
                .frame(width: 27, height: 27)
                .padding(2)
                .overlay { if selected { Circle().stroke(.white, lineWidth: 1.5) } }
                Text(name).font(.caption2).foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.locale(workoutLocale).month().day().weekday()))
        .accessibilityValue(active ? [count > 0 ? "운동 \(count)회" : nil, lessons > 0 ? "레슨 출석 \(lessons)회" : nil].compactMap { $0 }.joined(separator: ", ") : "운동 기록 없음")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        return VStack(alignment: .leading, spacing: 8) {
            Text("최근 운동").font(.headline)
            if types.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        typeButton(nil, selected: activeKind)
                        ForEach(types, id: \.self) { typeButton($0, selected: activeKind) }
                    }
                }
                .scrollIndicators(.hidden)
            }
            ForEach(matching.prefix(5)) { workoutRow($0, showDate: true) }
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
        Button { sheet = .detail(event.id) } label: {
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

private extension View {
    func workoutPanel() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.12)))
    }
}
