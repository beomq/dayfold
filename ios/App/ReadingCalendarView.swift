import SwiftUI

struct ReadingCalendarView: View {
    let entries: [JournalEntry]
    let routines: RoutineState
    @Binding var day: Date
    let onAdd: (Date) -> Void
    let onOpen: (JournalEntry) -> Void
    let onChange: () -> Void
    var isWide = false
    var onRoutine: ((DayRoutine, Date) -> Void)?

    @State private var errorMessage: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    private let accent = Color.teal

    var body: some View {
        let calendar = agendaCalendar
        let data = ReadingCalendarData(entries: entries, routines: routines, calendar: calendar)
        let month = data.month(containing: day)
        let rows = data.rows(on: day)
        let mark = data.quickMark(on: day)
        let layout = isWide && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        layout {
            VStack(alignment: .leading, spacing: 14) {
                RoleMonthGrid(day: $day, accent: accent, completed: month.completed, planned: month.planned,
                              completionSymbol: "bookmark.fill")
                if !month.completed.isEmpty {
                    Label("이달에 \(month.completed.count)일 읽었어요", systemImage: "book.pages")
                        .font(.subheadline.weight(.medium)).foregroundStyle(accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 14) {
                Text(day.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day().weekday(.wide)))
                    .font(.headline).accessibilityAddTraits(.isHeader)
                let isFuture = calendar.compare(day, to: Date(), toGranularity: .day) == .orderedDescending
                if !isFuture {
                    checkButton(mark: mark, hasRead: rows.contains(where: \.isRead), calendar: calendar)
                    Button {
                        if let mark { onOpen(mark) } else { onAdd(day) }
                    } label: {
                        Label("책·메모 남기기", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered).tint(accent)
                    .accessibilityIdentifier("readingAddDetail")
                }
                let detailed = rows.filter { $0.entry?.isPlainReadingMark != true }
                if isFuture && detailed.isEmpty {
                    Text("예정된 독서가 없어요.").foregroundStyle(.secondary).font(.subheadline)
                }
                ForEach(detailed) { row in
                    Divider()
                    if let entry = row.entry {
                        Button { onOpen(entry) } label: { rowLabel(row, actionable: true) }
                            .buttonStyle(.plain)
                    } else if let routine = row.routine, let onRoutine, !isFuture,
                              row.outcome == nil && routine.archivedDay == nil {
                        Button { onRoutine(routine, day) } label: { rowLabel(row, actionable: true) }
                            .buttonStyle(.plain)
                    } else {
                        rowLabel(row, actionable: false)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        }
        .alert("독서 기록을 변경하지 못했어요", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }

    private func checkButton(mark: JournalEntry?, hasRead: Bool, calendar: Calendar) -> some View {
        let mutable = !hasRead || mark != nil
        return Button {
            do {
                if let mark { try JournalStore.removeReadingMark(mark) }
                else { try JournalStore.markReading(on: day) }
                onChange()
            } catch {
                onChange()
                errorMessage = error.localizedDescription
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: hasRead ? "checkmark.circle.fill" : "circle")
                Text(calendar.isDateInToday(day) ? "오늘 읽음" : "이날 읽음").fontWeight(.semibold)
                Spacer()
                if mark != nil { Text("체크 취소").font(.caption) }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(hasRead ? accent : Color.primary)
            .background(accent.opacity(hasRead ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!mutable)
        .accessibilityValue(hasRead ? "읽음" : "미기록")
        .accessibilityIdentifier("readingQuickCheck")
    }

    private func rowLabel(_ row: ReadingCalendarRow, actionable: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.isRead ? "book.fill" : "book")
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                let state = row.check?.activityStatusText ?? (row.isRead ? "읽음" : "예정")
                let detail = [state, row.entry?.page.map { "\($0)쪽" }, row.routine?.timeMinutes.map(routineTimeText)]
                    .compactMap { $0 }.joined(separator: " · ")
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let note = row.entry?.note, !note.isEmpty {
                    Text(note).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if actionable { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
