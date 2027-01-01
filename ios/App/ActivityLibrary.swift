import SwiftUI

extension RoutineCheck {
    var activityStatusText: String {
        let status: String
        switch outcome {
        case .completed: return "완료"
        case .skipped: status = "건너뜀"
        case .deferred: status = deferredToDay.map { DayRoutine.monthDay($0) + "로 미룸" } ?? "미룸"
        }
        return [status, reason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ActivityDayRow: View {
    let routine: DayRoutine
    let state: RoutineState
    let day: Date
    let inLibrary: Bool
    let onCheck: () -> Void
    let onEdit: () -> Void
    let onChange: (RoutineState) -> Void
    let onDirtyChange: (Bool) -> Void

    @State private var showingMissed = false
    @State private var errorMessage: String?

    private var check: RoutineCheck? { state.check(routine, on: day, calendar: agendaCalendar) }
    private var isFuture: Bool { agendaCalendar.compare(day, to: Date(), toGranularity: .day) == .orderedDescending }
    private var editable: Bool { !isFuture && routine.archivedDay == nil }

    private var origins: String? {
        let key = DayRoutine.dayKey(day, calendar: agendaCalendar)
        let dates = state.checks.filter { $0.routineID == routine.id && $0.deferredToDay == key }
            .map(\.day).sorted().map(DayRoutine.monthDay)
        return dates.isEmpty ? nil : dates.joined(separator: ", ") + "에서 미룸"
    }

    private var icon: String {
        switch check?.outcome {
        case .completed: "checkmark.circle.fill"
        case .skipped: "minus.circle"
        case .deferred: "arrow.forward.circle"
        case nil: isFuture && !routine.isOnDemand ? "clock" : "circle"
        }
    }

    private var tint: Color {
        switch check?.outcome {
        case .completed: .teal
        case .deferred: .dayfoldAccent
        case nil: isFuture ? .secondary : .dayfoldAccent
        case .skipped: .secondary
        }
    }

    private var accessibilityStatus: String {
        let unrecorded = isFuture ? (routine.isOnDemand ? "한 날만 체크" : "예정") : "미완료"
        return [check?.activityStatusText ?? unrecorded, origins]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 3) {
            Button {
                if let check {
                    do { onChange(try JournalStore.undoRoutineCheck(check)) }
                    catch { errorMessage = error.localizedDescription }
                } else { onCheck() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.title3).foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(routine.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        let details = [routine.timeMinutes.map(routineTimeText),
                                       routine.isReading && routine.bookTitle != routine.title ? routine.bookTitle : nil]
                            .compactMap { $0 }
                        if !details.isEmpty {
                            Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        if let check, check.outcome != .completed {
                            Text(check.activityStatusText).font(.caption).foregroundStyle(.secondary)
                        }
                        if let origins { Text(origins).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 2)
                    if check?.outcome == .completed {
                        Text("완료").font(.caption.weight(.semibold)).foregroundStyle(.teal)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!editable)
            .accessibilityLabel([routine.title, routine.timeMinutes.map(routineTimeText),
                                 routine.isReading && routine.bookTitle != routine.title ? routine.bookTitle : nil]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue(accessibilityStatus)
            .accessibilityHint(!editable ? "" : (check == nil ? "이 날짜에 활동을 체크합니다." : "이 날짜의 체크를 취소합니다."))
            .accessibilityIdentifier((inLibrary ? "activityCheck-" : "routineCheck-") + routine.id.uuidString)
            if routine.archivedDay == nil {
                Menu {
                    if editable, check == nil, !routine.isOnDemand {
                        Button {
                            onDirtyChange(true)
                            showingMissed = true
                        } label: {
                            Label(agendaCalendar.isDateInToday(day) ? "오늘 못 했어요" : "이날 못 했어요",
                                  systemImage: "arrow.forward")
                        }
                        .accessibilityIdentifier("routineMiss-" + routine.id.uuidString)
                    }
                    Button(action: onEdit) {
                        Label(inLibrary ? "활동 편집" : "루틴 편집", systemImage: "pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.medium)).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(routine.title + " 더보기")
                .accessibilityIdentifier((inLibrary ? "activityMore-" : "routineEdit-") + routine.id.uuidString)
            }
        }
        .sheet(isPresented: $showingMissed, onDismiss: { onDirtyChange(false) }) {
            MissedActivityEditor(routine: routine, day: day, onSave: { reason, target in
                onChange(try JournalStore.recordMissedRoutine(routine, on: day, reason: reason, deferTo: target))
                showingMissed = false
            })
        }
        .alert("활동을 변경하지 못했어요", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }
}

private struct MissedActivityEditor: View {
    let routine: DayRoutine
    let day: Date
    let onSave: (String, Date?) throws -> Void

    private enum NextStep { case tomorrow, chooseDate, skip }
    @Environment(\.dismiss) private var dismiss
    @FocusState private var enteringReason: Bool
    @State private var action: NextStep?
    @State private var target: Date
    @State private var reason = ""
    @State private var errorMessage: String?
    @State private var discard = false
    @State private var saving = false

    init(routine: DayRoutine, day: Date, onSave: @escaping (String, Date?) throws -> Void) {
        self.routine = routine
        self.day = day
        self.onSave = onSave
        _target = State(initialValue: Self.nextDay(day))
    }

    private static func nextDay(_ day: Date) -> Date {
        let calendar = agendaCalendar
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day
    }

    private var dirty: Bool { action != nil || !reason.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(routine.title).font(.headline)
                    Text(day, format: .dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday())
                        .foregroundStyle(.secondary)
                }
                Section("어떻게 할까요?") {
                    option(.tomorrow, agendaCalendar.isDateInToday(day) ? "내일로 미루기" : "다음 날로 미루기",
                           icon: "arrow.forward", id: "routineMissTomorrow")
                    option(.chooseDate, "날짜 선택", icon: "calendar", id: "routineMissDate")
                    if action == .chooseDate {
                        DatePicker("다시 할 날", selection: $target, in: Self.nextDay(day)..., displayedComponents: .date)
                            .accessibilityIdentifier("routineMissTarget")
                    }
                    option(.skip, "이번엔 건너뛰기", icon: "minus.circle", id: "routineMissSkip")
                }
                Section("이유 (선택)") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 6)], spacing: 4) {
                        reasonButton("야근", id: "overtime")
                        reasonButton("컨디션", id: "condition")
                        reasonButton("다른 일정", id: "schedule")
                    }
                    TextField("직접 입력", text: $reason, axis: .vertical)
                        .lineLimit(1...4).focused($enteringReason)
                        .accessibilityLabel("이유 직접 입력").accessibilityIdentifier("routineMissReason")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("못 한 활동")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        if dirty { discard = true } else { dismiss() }
                    }
                    .alert("작성한 내용을 버릴까요?", isPresented: $discard) {
                        Button("계속 작성", role: .cancel) {}
                        Button("변경 사항 버리기", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", action: save)
                        .disabled(action == nil || saving)
                        .accessibilityIdentifier("routineMissSave")
                }
            }
            .alert("기록하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
        .interactiveDismissDisabled(dirty)
    }

    private func option(_ value: NextStep, _ label: String, icon: String, id: String) -> some View {
        Button {
            enteringReason = false
            action = value
        } label: {
            HStack {
                Label(label, systemImage: icon).foregroundStyle(.primary)
                Spacer()
                if action == value { Image(systemName: "checkmark").foregroundStyle(Color.dayfoldAccent) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(action == value ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func reasonButton(_ label: String, id: String) -> some View {
        Button {
            reason = reason == label ? "" : label
            enteringReason = false
        } label: {
            Text(label).font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(reason == label ? Color.dayfoldAccent.opacity(0.15) : Color(uiColor: .tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(reason == label ? .isSelected : [])
        .accessibilityIdentifier("routineReason-" + id)
    }

    private func save() {
        guard let action, !saving else { return }
        let deferTo: Date?
        switch action {
        case .tomorrow: deferTo = Self.nextDay(day)
        case .chooseDate: deferTo = target
        case .skip: deferTo = nil
        }
        saving = true
        do { try onSave(reason.trimmingCharacters(in: .whitespacesAndNewlines), deferTo) }
        catch { saving = false; errorMessage = error.localizedDescription }
    }
}

struct ActivityLibrary: View {
    let state: RoutineState
    let onChange: (RoutineState) -> Void
    let onReading: () -> Void
    let onDirtyChange: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var editing: ActivityEdit?
    @State private var errorMessage: String?

    private struct ActivityEdit: Identifiable {
        let routine: DayRoutine
        let isNew: Bool
        var id: UUID { routine.id }
    }

    init(state: RoutineState, day: Date, onChange: @escaping (RoutineState) -> Void,
         onReading: @escaping () -> Void, onDirtyChange: @escaping (Bool) -> Void = { _ in }) {
        self.state = state
        self.onChange = onChange
        self.onReading = onReading
        self.onDirtyChange = onDirtyChange
        _day = State(initialValue: day)
    }

    var body: some View {
        NavigationStack {
            List {
                dateBar
                let groups = ActivityDayGroups(state: state, day: day, calendar: agendaCalendar)
                if !groups.scheduled.isEmpty { activitySection("예정된 활동", routines: groups.scheduled) }
                if !groups.optional.isEmpty { activitySection("한 날만 체크", routines: groups.optional) }
                if groups.scheduled.isEmpty && groups.optional.isEmpty {
                    ContentUnavailableView("이날의 활동이 없어요", systemImage: "checklist",
                                           description: Text("＋를 눌러 자주 하는 활동을 추가하세요."))
                }
                let existing = Set((groups.scheduled + groups.optional).map(\.id))
                let otherDays = state.routines.filter {
                    !$0.isOnDemand && $0.archivedDay == nil && !existing.contains($0.id)
                }
                if !otherDays.isEmpty {
                    Section {
                        DisclosureGroup("다른 날의 활동") {
                            ForEach(otherDays.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { routine in
                                Button { editing = ActivityEdit(routine: routine, isNew: false) } label: {
                                    LabeledContent(routine.title, value: routine.weekSummary)
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("일정과 반복 요일을 편집합니다.")
                            }
                        }
                    }
                }
                weeklyTotals
                Section {
                    Button(action: onReading) {
                        Label("독서 기록", systemImage: "book")
                    }
                    .accessibilityIdentifier("activityReadingArchive")
                }
            }
            .navigationTitle(RecordLibrary.activity.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        var routine = DayRoutine(title: "", weekdays: Set(1...7), startDay: DayRoutine.dayKey(day))
                        routine.isOnDemand = true
                        editing = ActivityEdit(routine: routine, isNew: true)
                    } label: { Label("활동 추가", systemImage: "plus") }
                    .accessibilityIdentifier("activityAdd")
                }
            }
        }
        .accessibilityHidden(editing != nil)
        .sheet(item: $editing, onDismiss: { onDirtyChange(false) }) { selection in
            RoutineEditor(routine: selection.routine, isNew: selection.isNew, activityContext: true, onSave: { value in
                onChange(try JournalStore.saveRoutine(value, replacing: selection.isNew ? nil : selection.routine))
            }, onArchive: { original in
                onChange(try JournalStore.archiveRoutine(original, on: Date()))
            }, onClose: { editing = nil }, onDirtyChange: { dirty in
                if dirty { onDirtyChange(true) }
            })
        }
        .alert("활동을 체크하지 못했어요", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }

    private var dateBar: some View {
        HStack(spacing: 5) {
            dateButton(offset: -1)
            DatePicker("활동 날짜", selection: $day, displayedComponents: .date)
                .datePickerStyle(.compact).labelsHidden()
                .accessibilityIdentifier("activityDate")
            dateButton(offset: 1)
            Spacer(minLength: 1)
            Button("오늘") { day = Date() }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("activityDateToday")
        }
        .buttonStyle(.borderless)
    }

    private func dateButton(offset: Int) -> some View {
        Button {
            if let value = agendaCalendar.date(byAdding: .day, value: offset, to: day) { day = value }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(offset < 0 ? "이전 날" : "다음 날")
        .accessibilityIdentifier(offset < 0 ? "activityDatePrevious" : "activityDateNext")
    }

    private func activitySection(_ title: String, routines: [DayRoutine]) -> some View {
        Section(title) {
            ForEach(routines) { routine in
                ActivityDayRow(routine: routine, state: state, day: day, inLibrary: true,
                               onCheck: {
                    do { onChange(try JournalStore.completeRoutine(routine, on: day, page: nil, note: "")) }
                    catch { errorMessage = error.localizedDescription }
                }, onEdit: {
                    if let current = state.routines.first(where: { $0.id == routine.id }) {
                        editing = ActivityEdit(routine: current, isNew: false)
                    }
                }, onChange: onChange, onDirtyChange: onDirtyChange)
            }
        }
    }

    @ViewBuilder private var weeklyTotals: some View {
        let days = agendaWeek(containing: day, calendar: agendaCalendar)
        if let first = days.first, let last = days.last {
            let range = DayRoutine.dayKey(first)...DayRoutine.dayKey(last)
            let counts = Dictionary(grouping: state.checks.filter { $0.outcome == .completed && range.contains($0.day) },
                                    by: \.routineID)
            let logged = state.routines.filter { counts[$0.id] != nil }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            if !logged.isEmpty {
                Section(agendaCalendar.isDate(day, equalTo: Date(), toGranularity: .weekOfYear) ? "이번 주 활동" : "이 주의 활동") {
                    ForEach(logged) { routine in
                        LabeledContent(routine.title, value: "\(counts[routine.id]?.count ?? 0)일")
                    }
                }
            }
        }
    }
}
