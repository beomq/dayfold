import SwiftUI
import UserNotifications

struct RoutineEditor: View {
    let routine: DayRoutine
    let isNew: Bool
    let activityContext: Bool
    let onSave: (DayRoutine) throws -> Void
    let onArchive: (DayRoutine) throws -> Void
    let onClose: () -> Void
    let onDirtyChange: (Bool) -> Void

    private enum Field { case title, book }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @FocusState private var focus: Field?
    @State private var draft: DayRoutine
    @State private var lastTime: Int?
    @State private var lastReminder: Int?
    @State private var permissionRequest: UUID?
    @State private var permissionMessage: String?
    @State private var systemDenied = false
    @State private var discard = false
    @State private var archive = false
    @State private var errorMessage: String?
    @State private var finishing = false

    private let weekdayNames = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"]

    init(routine: DayRoutine, isNew: Bool, activityContext: Bool = false, onSave: @escaping (DayRoutine) throws -> Void,
         onArchive: @escaping (DayRoutine) throws -> Void, onClose: @escaping () -> Void,
         onDirtyChange: @escaping (Bool) -> Void) {
        self.routine = routine
        self.isNew = isNew
        self.activityContext = activityContext || routine.isOnDemand
        self.onSave = onSave
        self.onArchive = onArchive
        self.onClose = onClose
        self.onDirtyChange = onDirtyChange
        _draft = State(initialValue: routine)
    }

    private var dirty: Bool { draft != routine || permissionRequest != nil }

    private var valueToSave: DayRoutine {
        var result = draft
        result.title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let book = result.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        result.bookTitle = result.isReading ? (book.isEmpty ? result.title : book) : ""
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    Section {
                        TextField(activityContext ? "활동 이름" : "루틴 이름", text: $draft.title)
                            .font(.title3.weight(.semibold)).focused($focus, equals: .title)
                            .submitLabel(.done).onSubmit { focus = nil }
                            .accessibilityIdentifier("routineTitle")
                        LabeledContent("시작일") { Text(draft.startDay) }
                    }
                    if activityContext { activityModeSection }
                    if !draft.isOnDemand {
                        repeatSection
                        timeSection
                    }
                    Section {
                        Toggle(activityContext ? "독서 기록 연결" : "독서 루틴", isOn: $draft.isReading)
                            .accessibilityIdentifier("routineReading")
                        if draft.isReading {
                            TextField("책 제목 (선택)", text: $draft.bookTitle)
                                .focused($focus, equals: .book)
                                .submitLabel(.done).onSubmit { focus = nil }
                                .accessibilityIdentifier("routineBook")
                        }
                    } footer: {
                        if draft.isReading { Text("책 제목을 비워 두면 루틴 이름으로 독서 기록을 남겨요.") }
                    }
                    if !isNew {
                        Section {
                            Button(activityContext ? "활동 종료" : "루틴 종료", role: .destructive) { archive = true }
                                .accessibilityIdentifier("routineArchive")
                                .confirmationDialog(activityContext ? "이 활동을 종료할까요?" : "이 루틴을 종료할까요?", isPresented: $archive, titleVisibility: .visible) {
                                    Button("종료", role: .destructive) { finish { try onArchive(routine) } }
                                    Button("취소", role: .cancel) {}
                                } message: { Text("지금까지 남긴 수행 기록은 그대로 볼 수 있어요.") }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                saveBar
            }
            .navigationTitle(activityContext ? (isNew ? "새 활동" : "활동 편집") : (isNew ? "새 루틴" : "루틴 편집"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { if dirty { discard = true } else { onClose() } }
                        .confirmationDialog("작성한 변경 사항을 버릴까요?", isPresented: $discard, titleVisibility: .visible) {
                            Button("변경 사항 버리기", role: .destructive, action: onClose)
                            Button("계속 작성", role: .cancel) {}
                        }
                }
            }
            .alert("루틴을 변경하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
        .tint(Color.dayfoldAccent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .onChange(of: dirty, initial: true) { _, newValue in onDirtyChange(newValue) }
        .interactiveDismissDisabled(dirty)
        .task(id: permissionRequest) { await requestReminderIfNeeded() }
        .task(id: phase == .active && (draft.reminderMinutes != nil || systemDenied)) {
            guard phase == .active, draft.reminderMinutes != nil || systemDenied else { return }
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if !Task.isCancelled { systemDenied = status == .denied }
        }
    }

    private var activityModeSection: some View {
        Section("언제 기록할까요?") {
            modeButton("한 날만 체크", onDemand: true)
            modeButton("요일 지정", onDemand: false)
        }
    }

    private func modeButton(_ label: String, onDemand: Bool) -> some View {
        Button {
            guard draft.isOnDemand != onDemand else { return }
            draft.isOnDemand = onDemand
            if onDemand {
                permissionRequest = nil
                permissionMessage = nil
                systemDenied = false
            }
            focus = nil
        } label: {
            HStack {
                Text(label).foregroundStyle(.primary)
                Spacer()
                if draft.isOnDemand == onDemand {
                    Image(systemName: "checkmark").foregroundStyle(Color.dayfoldAccent)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(draft.isOnDemand == onDemand ? .isSelected : [])
        .accessibilityIdentifier(onDemand ? "routineOnDemand" : "routineWeekly")
    }

    private var repeatSection: some View {
        Section("반복 요일") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { presets }
                VStack(alignment: .leading, spacing: 6) { presets }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) { weekdayButtons }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 4),
                                         count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 4) { weekdayButtons }
            }
            if draft.weekdays.isEmpty {
                Text("반복할 요일을 하나 이상 골라 주세요.").font(.footnote).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var presets: some View {
        preset("매일", days: Set(1...7), id: "routineEveryDay")
        preset("평일", days: Set(2...6), id: "routineWorkdays")
    }

    private func preset(_ title: String, days: Set<Int>, id: String) -> some View {
        Button {
            draft.weekdays = days
            focus = nil
        } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6)
                .foregroundStyle(Color.dayfoldAccent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(draft.weekdays == days ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var weekdayButtons: some View {
        ForEach(1...7, id: \.self) { weekday in
            let name = weekdayNames[weekday - 1]
            let selected = draft.weekdays.contains(weekday)
            Button {
                if selected { draft.weekdays.remove(weekday) } else { draft.weekdays.insert(weekday) }
                focus = nil
            } label: {
                Text(String(name.prefix(1)))
                    .font(.body.weight(selected ? .bold : .regular))
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                    .background(selected ? Color.dayfoldAccent.opacity(0.15) : Color(uiColor: .tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(selected ? Color.dayfoldAccent : Color.primary)
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.dayfoldAccent, lineWidth: 1) }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("routineWeekday-" + String(weekday))
        }
    }

    private var timeSection: some View {
        Section("시간과 알림") {
            Toggle("루틴 시간 지정", isOn: Binding(get: { draft.timeMinutes != nil }, set: { enabled in
                if enabled { draft.timeMinutes = lastTime ?? 9 * 60 }
                else { lastTime = draft.timeMinutes; draft.timeMinutes = nil }
            }))
            .accessibilityIdentifier("routineTimed")
            if draft.timeMinutes != nil {
                timePicker("예정 시각", minutes: $draft.timeMinutes, id: "routineTime")
            }
            Toggle("선택한 요일에 알림", isOn: Binding(
                get: { draft.reminderMinutes != nil || permissionRequest != nil }, set: setReminder
            ))
            .accessibilityIdentifier("routineReminder")
            if draft.reminderMinutes != nil {
                timePicker("알림 시각", minutes: $draft.reminderMinutes, id: "routineReminderTime")
            }
            if systemDenied {
                Text("아이폰에서 Dayfold 알림이 꺼져 있어요. 루틴은 저장할 수 있어요.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link("알림 설정 열기", destination: url)
                }
            } else if let permissionMessage {
                Text(permissionMessage).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func timePicker(_ label: String, minutes: Binding<Int?>, id: String) -> some View {
        // A fixed UTC day lets the picker represent every wall-clock minute even on a DST change.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return DatePicker(label, selection: Binding(
            get: { Date(timeIntervalSinceReferenceDate: Double((minutes.wrappedValue ?? 0) * 60)) },
            set: { date in
                minutes.wrappedValue = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
            }
        ), displayedComponents: .hourAndMinute)
        .environment(\.timeZone, .gmt)
        .accessibilityIdentifier(id)
    }

    private func setReminder(_ enabled: Bool) {
        permissionMessage = nil
        systemDenied = false
        if enabled {
            permissionRequest = UUID()
        } else {
            permissionRequest = nil
            lastReminder = draft.reminderMinutes ?? lastReminder
            draft.reminderMinutes = nil
        }
    }

    private func requestReminderIfNeeded() async {
        guard let request = permissionRequest else { return }
        defer { if permissionRequest == request { permissionRequest = nil } }
        do {
            let allowed = try await RoutineNotifications.requestPermission()
            guard !Task.isCancelled, permissionRequest == request else { return }
            if allowed { draft.reminderMinutes = lastReminder ?? draft.timeMinutes ?? 9 * 60 }
            else { systemDenied = true }
        } catch {
            guard !Task.isCancelled, permissionRequest == request else { return }
            permissionMessage = "알림 권한을 확인하지 못했어요. 알림 없이 저장하거나 다시 켜 주세요."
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
                    .accessibilityIdentifier("routineDismissKeyboard")
                }
                Button {
                    let value = valueToSave
                    guard value.isValid, permissionRequest == nil else { return }
                    finish { try onSave(value) }
                } label: {
                    Text("저장").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .disabled(!valueToSave.isValid || permissionRequest != nil || finishing)
                .accessibilityIdentifier("routineSave")
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
        .background(.regularMaterial)
    }

    private func finish(_ operation: () throws -> Void) {
        guard !finishing else { return }
        finishing = true
        do {
            try operation()
            onClose()
        } catch {
            finishing = false
            errorMessage = error.localizedDescription
        }
    }
}
