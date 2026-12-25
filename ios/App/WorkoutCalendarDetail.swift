import SwiftUI

let workoutLocale = Locale(identifier: "ko_KR")

func workoutTimeText(_ seconds: Double, precise: Bool = false) -> String {
    let total = Int(seconds.rounded())
    let hour = total / 3600
    let minute = total / 60 % 60
    let second = total % 60
    var parts: [String] = []
    if hour > 0 { parts.append("\(hour)시간") }
    if minute > 0 { parts.append("\(minute)분") }
    if second > 0, precise || total < 60 { parts.append("\(second)초") }
    return parts.isEmpty ? "0분" : parts.joined(separator: " ")
}

extension WorkoutPeriodSummary {
    var durationText: String {
        count > 0 && timedCount == 0 ? "미기록" : workoutTimeText(seconds)
    }
}

func workoutStatus(_ event: DayEvent) -> String {
    switch event.checkIn {
    case .rest: "휴식"
    case .partial: "부분 완료"
    case .completed: "완료"
    case nil: event.workout?.actualMinutes == nil ? "예정" : "완료"
    }
}

func workoutSymbol(_ kind: String) -> String {
    switch kind {
    case "달리기", "러닝": "figure.run"
    case "걷기", "산책": "figure.walk"
    case "근력 운동", "근력", "웨이트", "PT": "dumbbell.fill"
    case "자전거", "사이클": "bicycle"
    case "수영": "figure.pool.swim"
    case "요가", "필라테스": "figure.yoga"
    case "하이킹", "등산": "figure.hiking"
    default: "figure.mixed.cardio"
    }
}

struct WorkoutCalendarDetail: View {
    let event: DayEvent
    let onEdit: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let metrics = event.workout?.healthMetrics
        let kind = WorkoutInsights.kind(of: event)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: workoutSymbol(kind))
                            .font(.largeTitle.weight(.medium)).foregroundStyle(.teal)
                            .frame(width: 60, height: 60)
                            .background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                        Text(event.title).font(.title.bold())
                        Text(event.start, format: .dateTime.locale(workoutLocale).year().month().day().weekday())
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text(workoutStatus(event))
                            if kind != event.title { Text("· " + kind) }
                            if event.workout?.healthWorkoutID != nil { Label("건강 기록", systemImage: "heart.fill") }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.teal)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if !event.allDay {
                            LabeledContent("운동 시각",
                                           value: event.start.formatted(.dateTime.locale(workoutLocale).hour().minute()))
                        }
                        if let goal = event.workout?.goalMinutes {
                            LabeledContent("목표 시간", value: "\(goal)분").padding(.top, event.allDay ? 0 : 8)
                        }
                    }
                    .font(.subheadline)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading),
                                             count: typeSize.isAccessibilitySize ? 1 : 2),
                              alignment: .leading, spacing: 10) {
                        if let seconds = WorkoutInsights.duration(of: event) {
                            metric("운동 시간", value: workoutTimeText(seconds, precise: true),
                                   symbol: "clock.fill", tint: .blue, id: "workoutDetailDuration")
                        }
                        if let calories = metrics?.kilocalories {
                            metric("활동 에너지", value: calories.formatted(.number.precision(.fractionLength(0))) + " kcal",
                                   symbol: "flame.fill", tint: .orange, id: "workoutDetailCalories")
                        }
                        if let meters = metrics?.distanceMeters {
                            let km = (meters / 1000).formatted(.number.precision(.fractionLength(0...2)))
                            metric("거리", value: km + " km", symbol: "point.topleft.down.to.point.bottomright.curvepath",
                                   tint: .teal, id: "workoutDetailDistance")
                        }
                        if let bpm = metrics?.averageHeartRate {
                            metric("평균 심박수", value: bpm.formatted(.number.precision(.fractionLength(0))) + " bpm",
                                   symbol: "heart.fill", tint: .pink, id: "workoutDetailHeartRate")
                        }
                    }
                    if !event.location.isEmpty { Label(event.location, systemImage: "mappin.and.ellipse").font(.subheadline) }
                    if !event.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("메모").font(.headline)
                            Text(event.notes).textSelection(.enabled)
                        }
                    }
                    if !event.external {
                        Button(action: onEdit) {
                            Label("운동 수정", systemImage: "pencil").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered).tint(.teal)
                        .accessibilityIdentifier("workoutDetailEdit")
                    }
                }
                .frame(maxWidth: 580, alignment: .leading).padding(20)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("workoutDetail")
            .navigationTitle("운동 상세").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
    }

    private func metric(_ label: String, value: String, symbol: String, tint: Color, id: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol).font(.headline).foregroundStyle(tint)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.15)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value).accessibilityIdentifier(id)
    }
}

struct WorkoutWeekReport: View {
    let insights: WorkoutInsights
    let calendar: Calendar
    let onOpenSticker: (DayEvent) -> Void
    @State private var weekDay: Date
    @Environment(\.dismiss) private var dismiss

    init(insights: WorkoutInsights, selectedDay: Date, calendar: Calendar,
         onOpenSticker: @escaping (DayEvent) -> Void) {
        self.insights = insights
        self.calendar = calendar
        self.onOpenSticker = onOpenSticker
        let latest = insights.week(containing: .now).interval.start
        let selected = insights.week(containing: selectedDay).interval.start
        // Start the current week's review with the most recent complete Sunday–Saturday period.
        _weekDay = State(initialValue: selected >= latest ? insights.previousWeek(before: latest).interval.start : selected)
    }

    var body: some View {
        let report = insights.week(containing: weekDay)
        let start = report.interval.start
        let end = calendar.date(byAdding: .day, value: -1, to: report.interval.end) ?? start
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let stickers = days.flatMap { insights.events(on: $0) }.filter { $0.checkIn != nil }
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 4) {
                        move(-1)
                        Spacer(minLength: 2)
                        VStack(spacing: 2) {
                            Text(start, format: .dateTime.locale(workoutLocale).year())
                                .font(.caption).foregroundStyle(.secondary)
                            Text(shortDate(start) + " – " + shortDate(end))
                                .font(.headline).monospacedDigit()
                        }
                        Spacer(minLength: 2)
                        move(1)
                            .disabled(start >= insights.week(containing: .now).interval.start)
                    }
                    LabeledContent("운동 횟수", value: "\(report.count)회")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("운동 횟수").accessibilityValue("\(report.count)회")
                        .accessibilityIdentifier("workoutReportCount")
                    LabeledContent("총 운동 시간", value: report.durationText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("총 운동 시간").accessibilityValue(report.durationText)
                        .accessibilityIdentifier("workoutReportTime")
                    if report.timedCount > 0, report.timedCount < report.count {
                        Text("시간을 기록한 \(report.timedCount)회의 합계예요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("운동한 날", value: "\(report.days)일")
                    if report.attendedLessons > 0 {
                        LabeledContent("레슨 출석", value: "\(report.attendedLessons)회")
                    }
                    LabeledContent("연속 기록", value: "\(insights.streak(through: min(end, .now)))주")
                }
                Section("종목별 횟수") {
                    if report.distribution.isEmpty {
                        Text("이 주에 완료한 운동이 없어요.").foregroundStyle(.secondary)
                    } else {
                        let maximum = report.distribution.map(\.count).max() ?? 1
                        ForEach(report.distribution) { category in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(category.name, systemImage: workoutSymbol(category.name))
                                    Spacer()
                                    Text("\(category.count)회").monospacedDigit()
                                }
                                ProgressView(value: Double(category.count), total: Double(maximum))
                                    .tint(.teal)
                            }
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(category.name).accessibilityValue("\(category.count)회")
                        }
                    }
                }
                if !stickers.isEmpty {
                    WorkoutStickerBook(events: stickers, selectedDay: weekDay, days: days,
                                       calendar: calendar, onOpen: onOpenSticker)
                        .listRowInsets(EdgeInsets())
                }
            }
            .accessibilityIdentifier("workoutReportList")
            .navigationTitle("주간 결산").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
    }

    private func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.locale(workoutLocale).month().day())
    }

    private func move(_ offset: Int) -> some View {
        Button {
            if let date = calendar.date(byAdding: .weekOfYear, value: offset, to: weekDay) { weekDay = date }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(offset < 0 ? "지난주" : "다음 주")
        .accessibilityIdentifier(offset < 0 ? "workoutReportPrevious" : "workoutReportNext")
    }
}
