import SwiftUI

func routineTimeText(_ minutes: Int) -> String {
    String(format: "%02d:%02d", minutes / 60, minutes % 60)
}

extension DayRoutine {
    var weekSummary: String {
        if isOnDemand { return "한 날만 체크" }
        switch weekdays {
        case Set(1...7): return "매일"
        case Set(2...6): return "평일"
        case [1, 7]: return "주말"
        default:
            let names = ["일", "월", "화", "수", "목", "금", "토"]
            return names.indices.filter { weekdays.contains($0 + 1) }.map { names[$0] }.joined(separator: "·")
        }
    }
}

struct RoutineSection: View {
    let state: RoutineState
    let day: Date
    let onAdd: () -> Void
    let onManage: () -> Void
    let onEdit: (DayRoutine) -> Void
    let onCheck: (DayRoutine) -> Void
    var onChange: (RoutineState) -> Void = { _ in }
    var onDirtyChange: (Bool) -> Void = { _ in }

    var body: some View {
        let calendar = agendaCalendar
        let routines = state.routines(on: day, calendar: calendar).sorted {
            ($0.timeMinutes ?? 1440, $0.title, $0.id.uuidString) < ($1.timeMinutes ?? 1440, $1.title, $1.id.uuidString)
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Label(calendar.isDateInToday(day) ? "오늘의 루틴" : "이날의 루틴", systemImage: "checklist")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 3)
                Button(action: onManage) {
                    Text("관리").font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("루틴 관리")
                .accessibilityIdentifier("routineManage")
                Button(action: onAdd) {
                    Image(systemName: "plus").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("루틴 추가")
                .accessibilityIdentifier("routineAdd")
            }
            if routines.isEmpty, state.routines.contains(where: { $0.archivedDay == nil && !$0.isOnDemand }) {
                Text("이날은 예정된 루틴이 없어요.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            ForEach(routines) { routine in
                Divider().accessibilityHidden(true)
                ActivityDayRow(routine: routine, state: state, day: day, inLibrary: false,
                               onCheck: { onCheck(routine) }, onEdit: { onEdit(routine) },
                               onChange: onChange, onDirtyChange: onDirtyChange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("routineDaySection")
    }
}

struct RoutineManager: View {
    let state: RoutineState
    let onAdd: () -> Void
    let onEdit: (DayRoutine) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let active = state.routines.filter { $0.archivedDay == nil }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        NavigationStack {
            List(active) { routine in
                Button { onEdit(routine) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: routine.isReading ? "book" : (routine.isOnDemand ? "checkmark.circle" : "repeat"))
                            .font(.body.weight(.medium))
                            .foregroundStyle(Color.dayfoldAccent)
                            .frame(width: 34, height: 34)
                            .background(Color.dayfoldAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(routine.title).font(.headline)
                            let schedule = [routine.weekSummary, routine.timeMinutes.map(routineTimeText)]
                                .compactMap { $0 }.joined(separator: " · ")
                            Text(schedule).font(.subheadline).foregroundStyle(.secondary)
                            if routine.isReading, routine.bookTitle != routine.title {
                                Text(routine.bookTitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if routine.reminderMinutes != nil {
                            Image(systemName: "bell").font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("알림 설정됨")
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("루틴을 편집합니다.")
                .accessibilityIdentifier("routineManageEntry-" + routine.id.uuidString)
            }
            .overlay {
                if active.isEmpty {
                    ContentUnavailableView("등록한 루틴이 없어요", systemImage: "checklist",
                                           description: Text("위의 추가 버튼으로 요일을 정해 보세요."))
                }
            }
            .navigationTitle("루틴 관리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onAdd) { Label("루틴 추가", systemImage: "plus") }
                        .accessibilityIdentifier("routineManagerAdd")
                }
            }
        }
    }
}

struct RoutineReadingCheck: View {
    let routine: DayRoutine
    let day: Date
    let onSave: (Int?, String) throws -> Void
    let onClose: () -> Void
    let onDirtyChange: (Bool) -> Void
    @State private var pageText = ""
    @State private var note = ""
    @State private var finishing = false
    @State private var confirmDiscard = false
    @State private var errorMessage: String?
    private enum Field { case page, note }
    @FocusState private var focus: Field?

    private var page: Int? { Int(pageText.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var hasPage: Bool { !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var invalidPage: Bool { hasPage && (page ?? 0) < 1 }
    private var dirty: Bool { hasPage || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(routine.bookTitle).font(.title3.bold())
                            Text(day, format: .dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday())
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "book").foregroundStyle(.teal)
                    }
                    .accessibilityElement(children: .combine)
                }
                Section {
                    HStack {
                        Text("읽은 쪽")
                        TextField("선택", text: $pageText).multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad).focused($focus, equals: .page)
                            .accessibilityLabel("읽은 쪽")
                            .accessibilityIdentifier("routineReadingPage")
                        Text("쪽").foregroundStyle(.secondary)
                    }
                    if invalidPage {
                        Text("쪽수는 1 이상의 정수로 입력해 주세요.").font(.footnote).foregroundStyle(.red)
                    }
                    TextField("기억할 문장이나 메모", text: $note, axis: .vertical)
                        .lineLimit(2...6).focused($focus, equals: .note)
                        .accessibilityIdentifier("routineReadingNote")
                } header: { Text("독서 기록 (선택)") }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 8) {
                    if focus != nil {
                        Button { focus = nil } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("입력 닫기")
                        .accessibilityIdentifier("routineReadingDismissKeyboard")
                    }
                    Button(action: save) {
                        Text("완료").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(finishing || invalidPage)
                    .accessibilityIdentifier("routineReadingSave")
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(.regularMaterial)
            }
            .navigationTitle("독서 루틴 완료")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        if dirty { confirmDiscard = true } else { onClose() }
                    }
                    .alert("작성한 독서 기록을 버릴까요?", isPresented: $confirmDiscard) {
                        Button("계속 작성", role: .cancel) {}
                        Button("변경 사항 버리기", role: .destructive, action: onClose)
                    }
                }
            }
            .alert("독서 기록을 저장하지 못했어요", isPresented: Binding(get: { errorMessage != nil },
                                                                   set: { if !$0 { errorMessage = nil } })) {
                Button("확인") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        .interactiveDismissDisabled(dirty)
        .onChange(of: dirty) { _, value in if value { onDirtyChange(true) } }
        .onDisappear { onDirtyChange(false) }
    }

    private func save() {
        guard !finishing, !invalidPage else { return }
        finishing = true
        do {
            try onSave(page, note.trimmingCharacters(in: .whitespacesAndNewlines))
            onClose()
        } catch {
            finishing = false
            errorMessage = error.localizedDescription
        }
    }
}
