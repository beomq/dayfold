import SwiftUI

struct ExpenseCalendarMonth {
    let entriesByDay: [Date: [JournalEntry]]
    let personalByDay: [Date: Decimal]
    let totals: ExpenseTotals

    init(entries: [JournalEntry], day: Date, calendar: Calendar) {
        var monthlyEntries: [JournalEntry] = []
        var grouped: [Date: [JournalEntry]] = [:]
        var personal: [Date: Decimal] = [:]
        if let month = calendar.dateInterval(of: .month, for: day) {
            for entry in entries where entry.kind == .expense {
                let date = entry.day(in: calendar.timeZone)
                guard date >= month.start && date < month.end else { continue }
                monthlyEntries.append(entry)
                grouped[date, default: []].append(entry)
                personal[date, default: 0] += Decimal(entry.personalExpense)
            }
        }
        entriesByDay = grouped.mapValues { records in
            records.sorted { lhs, rhs in
                let leftTime = lhs.payment?.paidAt ?? lhs.createdAt
                let rightTime = rhs.payment?.paidAt ?? rhs.createdAt
                return leftTime == rightTime ? lhs.id.uuidString < rhs.id.uuidString : leftTime > rightTime
            }
        }
        personalByDay = personal
        totals = ExpenseTotals(monthlyEntries)
    }
}

struct ExpenseCalendarView: View {
    let entries: [JournalEntry]
    @Binding var day: Date
    let onAdd: (Date) -> Void
    let onOpen: (JournalEntry) -> Void
    let onInbox: () -> Void
    var isWide = false

    @Environment(\.dynamicTypeSize) private var typeSize
    private let accent = Color.orange
    private let locale = Locale(identifier: "ko_KR")

    var body: some View {
        let calendar = agendaCalendar
        let month = ExpenseCalendarMonth(entries: entries, day: day, calendar: calendar)
        let layout = isWide && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            RoleMonthGrid(day: $day, accent: accent, completed: month.entriesByDay.mapValues(\.count),
                          planned: [], annotations: annotations(for: month)) {
                monthlySummary(month.totals)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            dayLedger(month, date: calendar.startOfDay(for: day))
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func monthlySummary(_ totals: ExpenseTotals) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            amountLine("이달 내 지출", amount: totals.personal, identifier: "expenseCalendarPersonal", prominent: true)
                .padding(.top, 4)
            if totals.paid != totals.personal {
                let paid = Text("결제 총액 \(won(totals.paid))")
                let due = Text("받을 돈 \(won(totals.outstanding))")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        paid
                        due
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 3) {
                        paid
                        due
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Divider().padding(.top, 4)
        }
    }

    private func amountLine(_ title: String, amount: Decimal, identifier: String, prominent: Bool = false) -> some View {
        let caption = Text(title).font(.subheadline.weight(.semibold))
        let value = Text(verbatim: won(amount))
            .font(prominent ? .title.weight(.bold) : .subheadline.weight(.semibold))
            .monospacedDigit()
            .accessibilityIdentifier(identifier)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                caption.fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                caption
                value.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dayLedger(_ month: ExpenseCalendarMonth, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text(date.formatted(.dateTime.locale(locale).month().day().weekday(.wide)))
                .font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.top, 5)
            if let rows = month.entriesByDay[date] {
                if rows.count > 1, let personal = month.personalByDay[date] {
                    amountLine("이날 내 지출", amount: personal, identifier: "expenseCalendarDayPersonal")
                }
                ForEach(rows) { entry in
                    if rows.first?.id != entry.id { Divider() }
                    JournalEntryRow(entry: entry, expenseStyle: .calendar, onOpen: onOpen)
                }
            } else {
                Text("이날의 지출 기록이 없어요.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
            Button { onAdd(day) } label: {
                Label("지출 추가", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("expenseCalendarAdd")
            Button(action: onInbox) {
                HStack {
                    Label(RecordLibrary.payments.title, systemImage: "creditcard")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.subheadline)
            .accessibilityHint("승인 문자를 가져오거나 결제를 약속에 연결합니다.")
            .accessibilityIdentifier("expenseCalendarInbox")
        }
    }

    private func annotations(for month: ExpenseCalendarMonth) -> [Date: RoleDayAnnotation] {
        var result: [Date: RoleDayAnnotation] = [:]
        for (date, amount) in month.personalByDay {
            let count = month.entriesByDay[date]?.count ?? 0
            let label = compactCalendarWon(amount)
            result[date] = RoleDayAnnotation(label: label, accessibilityValue: "결제 \(count)건, 내 지출 \(won(amount))")
        }
        return result
    }
}
