import SwiftUI

struct WorkoutActivityPicker: View {
    @Binding var selection: String?

    var body: some View {
        Picker("운동 종류", selection: $selection) {
            Text("선택 안 함").tag(nil as String?)
            ForEach(WorkoutRecord.manualActivities, id: \.self) { activity in
                Text(activity).tag(Optional(activity))
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("workoutActivityPicker")
    }
}

struct QuickRecordView: View {
    let events: [DayEvent]
    let fixesCategory: Bool
    let onSave: (DayEvent, DayEvent?) throws -> Void
    let onClose: () -> Void
    let onDirtyChange: (Bool) -> Void

    private enum Field { case title, minutes, note }
    @FocusState private var focus: Field?
    @State private var draft: QuickRecordDraft
    @State private var original: QuickRecordDraft
    @State private var confirmingDiscard = false
    @State private var narrowColumn = false
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(now: Date, category: EventCategory, events: [DayEvent], fixesCategory: Bool = false, initialEnd: Date? = nil,
         onSave: @escaping (DayEvent, DayEvent?) throws -> Void,
         onClose: @escaping () -> Void, onDirtyChange: @escaping (Bool) -> Void) {
        self.events = events
        self.fixesCategory = fixesCategory
        self.onSave = onSave
        self.onClose = onClose
        self.onDirtyChange = onDirtyChange
        var initial = QuickRecordDraft(now: now, category: category)
        if let initialEnd { initial.endedAt = min(now, initialEnd) }
        _draft = State(initialValue: initial)
        _original = State(initialValue: initial)
    }

    private var dirty: Bool { draft != original }
    private var recordTitle: String { fixesCategory ? "운동 기록 추가" : "방금 한 일 기록" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    activitySection
                    durationSection
                    Section {
                        TextField("메모 (선택)", text: $draft.note, axis: .vertical)
                            .lineLimit(1...4)
                            .focused($focus, equals: .note)
                            .accessibilityLabel("메모")
                            .accessibilityIdentifier("quickNote")
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                saveBar
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 300 } action: { narrowColumn = $0 }
            .navigationTitle(recordTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if narrowColumn {
                    ToolbarItem(placement: .title) {
                        // 줄이 바뀌어도 ‘한 일’은 붙여 둔다.
                        Text(recordTitle.replacing("한 일", with: "한\u{00A0}일"))
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(recordTitle)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        if dirty { confirmingDiscard = true } else { onClose() }
                    }
                    .alert("작성한 기록을 버릴까요?", isPresented: $confirmingDiscard) {
                        Button("계속 작성", role: .cancel) {}
                        Button("변경 사항 버리기", role: .destructive, action: onClose)
                    }
                }
            }
            .alert("기록을 저장하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("확인") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        .tint(.dayfoldAccent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .onChange(of: dirty, initial: true) { _, value in onDirtyChange(value) }
        .interactiveDismissDisabled(dirty)
    }

    private var activitySection: some View {
        Section {
            if draft.selectedWorkout == nil {
                TextField(fixesCategory ? "어떤 운동을 했나요?" : "방금 무엇을 했나요?", text: $draft.title)
                    .font(.title3.weight(.semibold))
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .accessibilityLabel("기록 제목")
                    .accessibilityIdentifier("quickTitle")
            }
            if !fixesCategory {
                Picker(selection: $draft.category) {
                    ForEach(EventCategory.allCases) { category in
                        Label(category.label, systemImage: category.symbol).tag(category)
                    }
                } label: { Label("분류", systemImage: "square.grid.2x2") }
                .pickerStyle(.menu)
                .tint(draft.category.tint)
                .accessibilityIdentifier("quickCategory")
            }

            if draft.category == .exercise {
                if draft.selectedWorkout == nil {
                    WorkoutActivityPicker(selection: $draft.manualActivityName)
                }
                let candidates = QuickRecordDraft.eligibleWorkouts(in: events, endingAt: draft.endedAt)
                if !candidates.isEmpty || draft.selectedWorkout != nil {
                    workoutMenu(candidates)
                }
            }
        } footer: {
            if let selected = draft.selectedWorkout {
                if let goal = selected.workout?.goalMinutes {
                    Text("기존 일정의 목표는 \(goal)분이에요. 여기에 실제 운동 시간과 메모를 더해요.")
                } else {
                    Text("기존 일정에 실제 운동 시간과 메모를 더해요.")
                }
            }
        }
    }

    private func workoutMenu(_ candidates: [DayEvent]) -> some View {
        Menu {
            Button("새 운동으로 기록") { draft.selectedWorkout = nil }
                .accessibilityIdentifier("quickWorkout-new")
            ForEach(candidates) { event in
                Button {
                    focus = nil
                    draft.selectedWorkout = event
                } label: {
                    if event.allDay {
                        Text("\(event.title) · 종일")
                    } else {
                        Text("\(event.title) · \(event.start, format: .dateTime.month().day().hour().minute())")
                    }
                }
                .accessibilityIdentifier("quickWorkout-" + event.id)
            }
        } label: {
            LabeledContent("운동 일정") {
                Text(draft.selectedWorkout?.title ?? "새 운동으로 기록")
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityIdentifier("quickWorkout")
    }

    private var durationSection: some View {
        Section {
            if draft.selectedWorkout == nil {
                DatePicker("끝난 시각", selection: $draft.endedAt, in: ...draft.openedAt,
                           displayedComponents: [.date, .hourAndMinute])
                    .accessibilityIdentifier("quickEnd")
            }
            LabeledContent(draft.category == .exercise ? "실제 운동 시간" : "소요 시간") {
                HStack(spacing: 4) {
                    TextField("분", text: $draft.minutesText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(maxWidth: 80)
                        .focused($focus, equals: .minutes)
                        .accessibilityLabel("소요 시간, 분")
                        .accessibilityIdentifier("quickMinutes")
                    Text("분").foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            HStack(spacing: 8) {
                ForEach([10, 15, 30], id: \.self) { minutes in
                    Button {
                        draft.minutesText = String(minutes)
                        focus = nil
                    } label: {
                        Text("\(minutes)분")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(.tint.opacity(draft.minutes == minutes ? 0.17 : 0.06),
                                        in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(draft.minutes == minutes ? .isSelected : [])
                    .accessibilityIdentifier("quickMinutes\(minutes)")
                }
            }
            .listRowSeparator(.hidden, edges: .top)
        } footer: {
            if draft.minutes == nil {
                Text("1~10,080분 사이의 정수를 입력해 주세요.")
                    .foregroundStyle(.red)
            }
        }
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if focus != nil {
                    Button { focus = nil } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("키보드 닫기")
                    .accessibilityIdentifier("quickDismissKeyboard")
                }
                Button(action: save) {
                    Text("기록 저장").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .disabled(draft.event == nil || isSaving)
                .accessibilityIdentifier("quickSave")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(.regularMaterial)
    }

    private func save() {
        guard !isSaving, let event = draft.event else { return }
        isSaving = true
        do {
            try onSave(event, draft.selectedWorkout)
            onClose()
        } catch {
            errorMessage = error.localizedDescription
            isSaving = false
        }
    }
}
