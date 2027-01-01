import SwiftUI

struct ActivityCalendarView: View {
    let state: RoutineState
    @Binding var day: Date
    let onCheck: (DayRoutine, Date) -> Void
    let onEdit: (DayRoutine) -> Void
    let onAdd: () -> Void
    let onChange: (RoutineState) -> Void
    let onDirtyChange: (Bool) -> Void
    var isWide = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filterID: UUID?
    @State private var monthExpanded = false

    var body: some View {
        let calendar = agendaCalendar
        let activity = state.routines.first { $0.id == filterID }
        let visible = activity.map { routine in
            RoutineState(routines: [routine], checks: state.checks.filter { $0.routineID == routine.id })
        } ?? state
        let twoColumns = isWide && !typeSize.isAccessibilitySize
        let showsMonth = twoColumns || monthExpanded
        let summary = ActivityCalendarSummary(state: visible, day: day, calendar: calendar,
                                              period: showsMonth ? .month : .weekOfYear)
        let groups = ActivityDayGroups(state: visible, day: day, calendar: calendar)
        let layout = twoColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        layout {
            VStack(alignment: .leading, spacing: 10) {
                RoleMonthGrid(day: $day, accent: .dayfoldAccent, completed: summary.completed, planned: summary.planned,
                              annotations: summary.annotations.mapValues {
                    RoleDayAnnotation(label: $0.symbols, accessibilityValue: $0.accessibilityValue)
                }, monthExpanded: twoColumns ? nil : $monthExpanded)
                if showsMonth && (!summary.completed.isEmpty || summary.skipped > 0 || summary.deferred > 0) {
                    let totals = [(summary.completed.values.reduce(0, +), "✓ 완료"),
                                  (summary.skipped, "− 건너뜀"), (summary.deferred, "→ 미룸")]
                    Text(totals.filter { $0.0 > 0 }.map { "\($0.1) \($0.0)회" }.joined(separator: "   "))
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        .accessibilityLabel("이달의 활동")
                        .accessibilityValue(totals.filter { $0.0 > 0 }.map { "\($0.1) \($0.0)회" }.joined(separator: ", "))
                }
                if state.routines.count > 1 { filterMenu(activity) }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(day.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day().weekday(.wide)))
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 6)
                    if twoColumns || state.routines.isEmpty {
                        Button(action: onAdd) {
                            Label("활동 등록", systemImage: "plus").font(.subheadline.weight(.medium))
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("activityCalendarAdd")
                    }
                }
                if groups.scheduled.isEmpty && groups.optional.isEmpty {
                    Text("이날의 활동이 없어요.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                rows(groups.scheduled, title: "루틴")
                rows(groups.optional, title: "한 날만 체크")
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        }
        .onChange(of: state.routines.map(\.id)) { previous, current in
            if filterID != nil, !Set(current).isSubset(of: Set(previous)) { filterID = nil }
        }
    }

    private func filterMenu(_ selected: DayRoutine?) -> some View {
        Menu {
            Picker("활동 선택", selection: $filterID) {
                Text("모든 활동").tag(UUID?.none)
                ForEach(state.routines.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { routine in
                    Text(routine.archivedDay == nil ? routine.title : routine.title + " (종료)")
                        .tag(Optional(routine.id))
                }
            }
        } label: {
            Label(selected?.title ?? "모든 활동", systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
        .accessibilityLabel("활동 필터")
        .accessibilityValue(selected?.title ?? "모든 활동")
        .accessibilityIdentifier("activityCalendarFilter")
    }

    @ViewBuilder private func rows(_ routines: [DayRoutine], title: String) -> some View {
        if !routines.isEmpty {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(routines) { routine in
                Divider().accessibilityHidden(true)
                ActivityDayRow(routine: routine, state: state, day: day, inLibrary: true,
                               onCheck: { onCheck(routine, day) }, onEdit: { onEdit(routine) },
                               onChange: onChange, onDirtyChange: onDirtyChange)
            }
        }
    }
}
