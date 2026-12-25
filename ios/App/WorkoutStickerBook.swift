import SwiftUI

struct WorkoutStickerBook: View {
    let events: [DayEvent]
    let selectedDay: Date
    let days: [Date]
    let calendar: Calendar
    let onOpen: (DayEvent) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var workouts: [DayEvent] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: selectedDay) else { return [] }
        return events.filter {
            !$0.external && $0.category == .exercise && $0.start >= week.start && $0.start < week.end
        }
        .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    var body: some View {
        let week = workouts
        if !week.isEmpty {
            let stickers = week.filter { $0.checkIn != nil }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Label("운동 스티커북", systemImage: "book.pages")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !stickers.isEmpty {
                        Text("스티커 \(stickers.count)장")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    stickerStrip(stickers)
                    ScrollView(.horizontal) { stickerStrip(stickers) }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.28), value: stickers.map(\.id))

            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
        }
    }

    private func stickerStrip(_ stickers: [DayEvent]) -> some View {
        let byDay = Dictionary(grouping: stickers) { calendar.startOfDay(for: $0.start) }
        return HStack(alignment: .top, spacing: 0) {
            ForEach(days, id: \.self) { day in
                let marks = byDay[calendar.startOfDay(for: day)] ?? []
                let date = KoreanCalendarDay(day, calendar: calendar)
                VStack(spacing: 0) {
                    Text(day, format: .dateTime.locale(Locale(identifier: "ko_KR")).weekday(.narrow))
                        .font(.caption.weight(calendar.isDate(day, inSameDayAs: selectedDay) ? .bold : .regular))
                        .foregroundStyle(date.kind.ink(onDark: colorScheme == .dark, otherwise: .secondary))
                        .accessibilityHidden(true)
                    if marks.isEmpty {
                        Circle()
                            .strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .frame(width: 27, height: 27)
                            .frame(height: 44)
                            .accessibilityHidden(true)
                    } else {
                        HStack(spacing: 0) {
                            ForEach(marks) { event in
                                if let result = event.checkIn { stickerButton(event, result: result) }
                            }
                        }
                    }
                }
                .frame(minWidth: 44, maxWidth: .infinity)
            }
        }
    }

    private func stickerButton(_ event: DayEvent, result: WorkoutCheckIn) -> some View {
        let holiday = KoreanCalendarDay(event.start, calendar: calendar).holidayName
        return Button { onOpen(event) } label: {
            sticker(result)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([event.title, result.label, holiday].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(event.allDay
            ? Text(event.start, format: .dateTime.month().day().weekday())
            : Text(event.start, format: .dateTime.month().day().weekday().hour().minute()))
        .accessibilityHint("이 운동 일정과 메모를 엽니다.")
        .accessibilityIdentifier("workoutSticker-" + event.id)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    private func sticker(_ result: WorkoutCheckIn) -> some View {
        let tint = result.stickerColor
        return Image(systemName: result.symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 33, height: 33)
            .background(tint.opacity(0.15), in: Circle())
            .overlay(Circle().strokeBorder(tint.opacity(0.3), lineWidth: 1))
            .rotationEffect(.degrees(result == .rest ? 6 : -8))
    }

}

struct WorkoutCheckInButtons: View {
    let event: DayEvent
    let onCheckIn: (WorkoutCheckIn) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let now = Date()
        TimelineView(.explicit(event.start > now ? [now, event.start] : [now])) { context in
            if event.start <= context.date {
                choices.padding(.horizontal, 12).padding(.bottom, 9)
            }
        }
    }

    private var choices: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 5))
        return layout {
            ForEach(WorkoutCheckIn.allCases) { result in
                Button { onCheckIn(result) } label: {
                    Text(result.label)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(result.stickerColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(event.title + ", " + result.label)
                .accessibilityIdentifier("workoutCheckIn-" + event.id + "-" + result.rawValue)
            }
        }
    }
}

private extension WorkoutCheckIn {
    var stickerColor: Color {
        switch self {
        case .completed: return .teal
        case .partial: return .indigo
        case .rest: return .orange
        }
    }
}
