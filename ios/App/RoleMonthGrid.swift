import SwiftUI

struct RoleDayAnnotation {
    let label: String
    let accessibilityValue: String
}

struct CalendarWeekdayLabel: View {
    let symbol: String
    let column: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let kind: KoreanCalendarDay.Kind = column == 0 ? .sunday : (column == 6 ? .saturday : .ordinary)
        Text(symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(kind.ink(onDark: colorScheme == .dark, otherwise: .primary.opacity(0.76)))
            .accessibilityHidden(true)
    }
}

struct CalendarDateCell<Marker: View>: View {
    let number: String
    let emphasized: Bool
    var underlined = false
    let ink: Color
    @ViewBuilder let marker: () -> Marker

    var body: some View {
        ZStack {
            // The column supplies the width. At larger type sizes the content can request more height.
            Color.clear.aspectRatio(1, contentMode: .fit)
            VStack(spacing: 2) {
                Text(verbatim: "0")
                    .hidden()
                    .frame(maxWidth: .infinity)
                    .overlay {
                        Text(verbatim: number)
                            .underline(underlined)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    .font(.subheadline.weight(emphasized ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink)
                marker()
            }
            .padding(.vertical, 2)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RoleMonthGrid<Summary: View>: View {
    @Binding var day: Date
    let accent: Color
    let completed: [Date: Int]
    let planned: Set<Date>
    let annotations: [Date: RoleDayAnnotation]
    let calendar: Calendar
    let monthExpanded: Binding<Bool>?
    let completionSymbol: String?
    private let summary: Summary

    @Environment(\.colorScheme) private var colorScheme
    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7)
    private var showsWeek: Bool { monthExpanded?.wrappedValue == false }

    init(day: Binding<Date>, accent: Color, completed: [Date: Int], planned: Set<Date>,
         annotations: [Date: RoleDayAnnotation] = [:], calendar: Calendar = agendaCalendar,
         monthExpanded: Binding<Bool>? = nil, completionSymbol: String? = nil,
         @ViewBuilder summary: () -> Summary = { EmptyView() }) {
        _day = day
        self.accent = accent
        self.completed = completed
        self.planned = planned
        self.annotations = annotations
        self.calendar = calendar
        self.monthExpanded = monthExpanded
        self.completionSymbol = completionSymbol
        self.summary = summary()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    periodTitle.fixedSize()
                    Spacer(minLength: 8)
                    periodControls
                }
                VStack(alignment: .leading, spacing: 6) {
                    periodTitle
                    periodControls
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                HStack(spacing: 0) {
                    EllipticalGradient(colors: [.orange.opacity(0.12), .clear], endRadiusFraction: 0.5)
                    EllipticalGradient(colors: [.dayfoldAccent.opacity(0.14), .clear], endRadiusFraction: 0.5)
                }
                .allowsHitTesting(false)
            }
            summary
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(0..<7, id: \.self) { column in
                    CalendarWeekdayLabel(symbol: calendar.veryShortStandaloneWeekdaySymbols[column], column: column)
                }
                if showsWeek {
                    ForEach(agendaWeek(containing: day, calendar: calendar), id: \.self) { date in
                        dayButton(date, number: calendar.component(.day, from: date))
                    }
                } else if let month = calendar.dateInterval(of: .month, for: day),
                          let dates = calendar.range(of: .day, in: .month, for: day) {
                    let leading = calendar.component(.weekday, from: month.start) - 1
                    ForEach(0..<leading, id: \.self) { _ in
                        Color.clear.frame(height: 1).accessibilityHidden(true)
                    }
                    ForEach(Array(dates), id: \.self) { number in
                        if let date = calendar.date(byAdding: .day, value: number - 1, to: month.start) {
                            dayButton(calendar.startOfDay(for: date), number: number)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var periodTitle: some View {
        let year = calendar.component(.year, from: day).formatted(.number.grouping(.never))
        let month = calendar.component(.month, from: day)
        let title = "\(year)년 \(month)월"
        let heading = VStack(alignment: .leading, spacing: 1) {
            Text("\(year)년")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(month)월")
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                if monthExpanded != nil {
                    Image(systemName: showsWeek ? "chevron.down" : "chevron.up")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
        }
        if let monthExpanded {
            Button { monthExpanded.wrappedValue.toggle() } label: {
                heading.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(showsWeek ? "주간" : "월간")
            .accessibilityHint(showsWeek ? "한 달 전체를 펼칩니다." : "선택한 주만 표시합니다.")
            .accessibilityIdentifier("activityCalendarPeriodToggle")
        } else {
            heading
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("roleMonthTitle")
        }
    }

    private var periodControls: some View {
        HStack(spacing: 0) {
            periodArrow(-1)
            Button { day = calendar.startOfDay(for: Date()) } label: {
                Text("오늘")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.dayfoldAccent)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("오늘로 이동")
            .accessibilityIdentifier("roleMonthToday")
            periodArrow(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(.plain)
        // The title's gradient sits behind these controls, so clear glass has colour to bend.
        .dayfoldGlass(in: Capsule())
    }

    private func periodArrow(_ offset: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: showsWeek ? .weekOfYear : .month, value: offset, to: day) {
                day = calendar.startOfDay(for: next)
            }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((offset < 0 ? "이전 " : "다음 ") + (showsWeek ? "주" : "달"))
        .accessibilityIdentifier((showsWeek ? "roleWeek" : "roleMonth") + (offset < 0 ? "Previous" : "Next"))
    }

    private func dayButton(_ date: Date, number: Int) -> some View {
        let count = completed[date, default: 0]
        let hasPlan = planned.contains(date)
        let annotation = annotations[date]
        let selected = calendar.isDate(date, inSameDayAs: day)
        let today = calendar.isDateInToday(date)
        let koreanDay = KoreanCalendarDay(date, calendar: calendar)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let weekday = calendar.weekdaySymbols[calendar.component(.weekday, from: date) - 1]
        let spoken = ["\(calendar.component(.month, from: date))월 \(number)일 \(weekday)",
                      koreanDay.holidayName, today ? "오늘" : nil].compactMap { $0 }.joined(separator: ", ")
        let status = [count > 0 ? "완료 \(count)건" : nil, hasPlan ? "예정 있음" : nil]
            .compactMap { $0 }.joined(separator: ", ")

        return Button { day = date } label: {
            CalendarDateCell(number: String(number), emphasized: selected || today, underlined: today,
                             ink: koreanDay.kind.ink(onDark: colorScheme == .dark, otherwise: .primary)) {
                // A caption line reserves the same space even on days without a record.
                Text(verbatim: "0")
                    .hidden()
                    .frame(maxWidth: .infinity)
                    .overlay {
                        if let annotation {
                            ViewThatFits(in: .horizontal) {
                                Text(verbatim: annotation.label)
                                    .monospacedDigit()
                                    .fixedSize()
                                Circle().fill(accent).frame(width: 5, height: 5)
                            }
                            .padding(.horizontal, 2)
                        } else {
                            HStack(spacing: 3) {
                                if count > 0 {
                                    if let completionSymbol {
                                        Image(systemName: completionSymbol)
                                            .font(.caption2.weight(.bold)).foregroundStyle(accent)
                                    } else {
                                        Circle().fill(accent).frame(width: 5, height: 5)
                                    }
                                }
                                if hasPlan { Circle().strokeBorder(accent, lineWidth: 1.2).frame(width: 6, height: 6) }
                            }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .accessibilityHidden(true)
            }
            .background {
                if selected { shape.fill(accent.opacity(colorScheme == .dark ? 0.21 : 0.13)) }
            }
            .overlay { if selected { shape.strokeBorder(accent, lineWidth: 1.5) } }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityValue(annotation?.accessibilityValue ?? status)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("roleDay-" + DayRoutine.dayKey(date, calendar: calendar))
    }
}
