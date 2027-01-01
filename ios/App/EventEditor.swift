import SwiftUI

// Timed intervals use instants. All-day intervals start and end at local day boundaries.
private struct EditorInterval: Equatable {
    var start: Date
    var end: Date
    private(set) var allDay: Bool

    private let calendar: Calendar
    private var timedStart: Date
    private var timedEnd: Date
    private var endsAtMidnight: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.start == rhs.start && lhs.end == rhs.end && lhs.allDay == rhs.allDay
    }

    init(start: Date, end: Date, allDay: Bool, calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
        self.allDay = allDay
        self.start = allDay ? calendar.startOfDay(for: start) : start
        self.end = allDay ? calendar.startOfDay(for: end) : end
        if allDay {
            timedStart = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start) ?? start
            timedEnd = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: start) ?? end
            endsAtMidnight = false
        } else {
            timedStart = start
            timedEnd = end
            endsAtMidnight = end == calendar.startOfDay(for: end)
        }
    }

    private func shiftDay(_ day: Date, by count: Int) -> Date {
        calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: day)) ?? day
    }

    var displayEnd: Date {
        allDay ? shiftDay(end, by: -1) : end
    }

    mutating func moveStart(to value: Date) {
        if allDay {
            let length = calendar.dateComponents([.day], from: start, to: end).day ?? 1
            start = calendar.startOfDay(for: value)
            end = shiftDay(start, by: max(1, length))
        } else {
            let duration = end.timeIntervalSince(start)
            start = value
            end = value.addingTimeInterval(duration > 0 ? duration : 3600)
        }
    }

    mutating func moveEnd(to value: Date) {
        end = allDay ? shiftDay(value, by: 1) : value
    }

    private func time(of clock: Date, on day: Date) -> Date {
        if calendar.isDate(clock, inSameDayAs: day) { return clock }
        return calendar.date(
            bySettingHour: calendar.component(.hour, from: clock),
            minute: calendar.component(.minute, from: clock),
            second: calendar.component(.second, from: clock),
            of: day, matchingPolicy: .nextTimePreservingSmallerComponents
        ) ?? day
    }

    mutating func setAllDay(_ newValue: Bool) {
        guard newValue != allDay else { return }
        if newValue {
            timedStart = start
            timedEnd = end
            endsAtMidnight = end == calendar.startOfDay(for: end)
            start = calendar.startOfDay(for: start)
            let exclusiveEnd = endsAtMidnight ? calendar.startOfDay(for: end) : shiftDay(end, by: 1)
            end = max(shiftDay(start, by: 1), exclusiveEnd)
        } else {
            let endDay = endsAtMidnight ? end : displayEnd
            start = time(of: timedStart, on: start)
            end = time(of: timedEnd, on: endDay)
            if end <= start { end = start.addingTimeInterval(3600) }
        }
        allDay = newValue
    }
}

private struct EventDraft: Equatable {
    var title: String
    var category: EventCategory
    var schedule: EditorInterval
    var location: String
    var notes: String
    var goal: String
    var actual: String
    var healthWorkoutID: String?
    var healthMetrics: HealthWorkoutMetrics?
    var manualActivityName: String?
    private var selectedCheckIn: WorkoutCheckIn?
    private var minutesAtCheckIn: Int?
    var reminderEnabled: Bool

    // A new manual duration supersedes rest, but undoing the edit or picking rest again keeps it.
    var checkIn: WorkoutCheckIn? {
        get {
            if selectedCheckIn == .rest, healthWorkoutID == nil,
               let recorded = minutes(actual), recorded != minutesAtCheckIn { return nil }
            return selectedCheckIn
        }
        set {
            selectedCheckIn = newValue
            minutesAtCheckIn = minutes(actual)
        }
    }

    init(event: DayEvent?, start: Date, end: Date?, category: EventCategory) {
        let minute = Calendar.autoupdatingCurrent.dateInterval(of: .minute, for: start)?.start ?? start
        let first = event?.start ?? minute
        title = event?.title ?? ""
        self.category = event?.category ?? category
        schedule = EditorInterval(start: first, end: event?.end ?? end ?? first.addingTimeInterval(3600),
                                  allDay: event?.allDay ?? false)
        location = event?.location ?? ""
        notes = event?.notes ?? ""
        goal = event?.workout?.goalMinutes.map { String($0) } ?? ""
        actual = event?.workout?.actualMinutes.map { String($0) } ?? ""
        healthWorkoutID = event?.workout?.healthWorkoutID
        healthMetrics = event?.workout?.healthMetrics
        manualActivityName = event?.workout?.manualActivityName
        selectedCheckIn = event?.checkIn
        minutesAtCheckIn = event?.workout?.actualMinutes
        reminderEnabled = event?.checkInReminder == true
    }

    mutating func moveStart(to newStart: Date, calendar: Calendar = .autoupdatingCurrent) {
        let previousStart = schedule.start
        schedule.moveStart(to: newStart)
        if healthWorkoutID != nil, !calendar.isDate(previousStart, inSameDayAs: schedule.start) {
            actual = ""
            healthWorkoutID = nil
            healthMetrics = nil
        }
    }

    func minutes(_ text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy(\.isNumber),
              let value = Int(text), WorkoutRecord.minuteRange.contains(value) else { return nil }
        return value
    }

    var validMinutes: Bool {
        category != .exercise || ((goal.isEmpty || minutes(goal) != nil) && (actual.isEmpty || minutes(actual) != nil))
    }

    var workout: WorkoutRecord? {
        guard category == .exercise, !goal.isEmpty || !actual.isEmpty || manualActivityName != nil else { return nil }
        return WorkoutRecord(goalMinutes: minutes(goal), actualMinutes: minutes(actual), healthWorkoutID: healthWorkoutID,
                             manualActivityName: manualActivityName, healthMetrics: healthMetrics)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.title == rhs.title, lhs.category == rhs.category, lhs.schedule == rhs.schedule,
              lhs.location == rhs.location, lhs.notes == rhs.notes else { return false }
        guard lhs.category == .exercise else { return true }
        return lhs.goal == rhs.goal && lhs.actual == rhs.actual && lhs.healthWorkoutID == rhs.healthWorkoutID
            && lhs.manualActivityName == rhs.manualActivityName && lhs.healthMetrics == rhs.healthMetrics
            && lhs.checkIn == rhs.checkIn && lhs.reminderEnabled == rhs.reminderEnabled
    }
}

/// Names a saved item in a confirmation. A long title is shortened so that the buttons stay on screen.
func confirmationTarget(_ date: Date, _ title: String) -> String {
    let day = date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday())
    return day + " " + confirmationName(title)
}

func confirmationName(_ title: String) -> String {
    "‘" + (title.count > 40 ? String(title.prefix(40)) + "…" : title) + "’"
}

extension DayEvent {
    func deletionNotice(linkedRecords: Int) -> String {
        let target = confirmationTarget(start, title)
        // The actual minutes and the answer live in the event itself, unlike the linked records.
        let hasResult = checkIn != nil || workout?.actualMinutes != nil
        let erased = target + (hasResult ? " 일정과 여기에 남긴 운동 결과가 지워" : " 일정이 지워")
        return linkedRecords == 0 ? erased + "져요." : erased + "지고, 연결된 기록 \(linkedRecords)개는 남아요."
    }
}

struct EventEditor: View {
    let event: DayEvent?
    let events: [DayEvent]
    let inWorkoutArchive: Bool
    let onSave: (DayEvent) throws -> Void
    let onDelete: (DayEvent) throws -> Void
    let onClose: () -> Void
    let onDirtyChange: (Bool) -> Void
    let linkedEntries: [JournalEntry]
    /// Records of other iPhone calendar events. Some may be of this one from before it was moved.
    let otherEntries: [JournalEntry]
    let onAddJournal: (() -> Void)?
    let onOpenJournal: (JournalEntry) -> Void

    private enum Field { case title, notes, location, goal, actual }
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focus: Field?
    @State private var draft: EventDraft
    @State private var original: EventDraft
    @State private var draftID: String
    @State private var previousExpanded = true
    @State private var showImport = false
    @State private var showPlaces = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var errorMessage: String?
    @State private var isFinishing = false
    @State private var permissionRequest: UUID?
    @State private var permissionMessage: String?
    @State private var systemAllowsReminders: Bool?
    @State private var movedRecords: Set<UUID> = []

    init(
        event: DayEvent?, start: Date, lastCategory: EventCategory, events: [DayEvent], end: Date? = nil,
        inWorkoutArchive: Bool = false,
        onSave: @escaping (DayEvent) throws -> Void,
        onDelete: @escaping (DayEvent) throws -> Void,
        onClose: @escaping () -> Void, onDirtyChange: @escaping (Bool) -> Void = { _ in },
        linkedEntries: [JournalEntry] = [], otherEntries: [JournalEntry] = [], onAddJournal: (() -> Void)? = nil,
        onOpenJournal: @escaping (JournalEntry) -> Void = { _ in }, initialPlace: SavedPlace? = nil
    ) {
        self.event = event
        self.events = events
        self.inWorkoutArchive = inWorkoutArchive
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose
        self.onDirtyChange = onDirtyChange
        self.linkedEntries = linkedEntries
        self.otherEntries = otherEntries
        self.onAddJournal = onAddJournal
        self.onOpenJournal = onOpenJournal
        var initial = EventDraft(event: event, start: start, end: end, category: lastCategory)
        if event == nil, let initialPlace { initial.location = initialPlace.scheduleLocation }
        _draft = State(initialValue: initial)
        _original = State(initialValue: initial)
        _draftID = State(initialValue: event?.id ?? UUID().uuidString)
    }

    private var readOnly: Bool { event?.external == true }
    private var dirty: Bool { draft != original }
    private var cleanTitle: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !cleanTitle.isEmpty && draft.schedule.end > draft.schedule.start && draft.validMinutes && !isFinishing && permissionRequest == nil
    }
    private var canEnableReminder: Bool {
        draft.category == .exercise && !draft.schedule.allDay && savedCheckIn == nil && draft.schedule.end > Date()
    }
    private var savedCheckIn: WorkoutCheckIn? {
        draft.category == .exercise && draft.schedule.start <= Date() ? draft.checkIn : nil
    }
    private var checkSystemPermission: Bool {
        scenePhase == .active && !readOnly && draft.category == .exercise && permissionRequest == nil
    }
    private var reminderHint: String? {
        if draft.reminderEnabled && systemAllowsReminders == false {
            return "아이폰 설정에서 Dayfold 알림이 꺼져 있어요. 스티커북에서는 직접 기록할 수 있어요."
        }
        return permissionMessage
    }
    private var screenTitle: String {
        if inWorkoutArchive { return "운동 편집" }
        return readOnly ? "일정 상세" : (event == nil ? "새 일정" : "일정 편집")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if readOnly, let event {
                    externalDetails(event)
                } else {
                    editorForm
                    saveBar
                }
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(readOnly ? "닫기" : "취소") {
                        if dirty { confirmingDiscard = true } else { onClose() }
                    }
                    .alert("작성한 변경 사항을 버릴까요?", isPresented: $confirmingDiscard) {
                        Button("계속 작성", role: .cancel) {}
                        Button("변경 사항 버리기", role: .destructive, action: onClose)
                    }
                }
            }
            .alert("일정을 변경하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("확인") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        .tint(Color.dayfoldAccent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .onChange(of: dirty, initial: true) { _, value in onDirtyChange(value) }
        .interactiveDismissDisabled(dirty)
        .sheet(isPresented: $showImport) {
            WorkoutImportView(day: draft.schedule.start) { selected in
                draft.actual = String(selected.minutes)
                draft.healthWorkoutID = selected.id.uuidString
                draft.healthMetrics = selected.metrics
            }
        }
        .sheet(isPresented: $showPlaces) {
            SavedPlacesView(onPick: { place in
                draft.location = place.scheduleLocation
                showPlaces = false
            })
        }
        .onChange(of: canEnableReminder) { _, enabled in
            if !enabled {
                permissionRequest = nil
                permissionMessage = nil
            }
        }
        .task(id: event?.id) {
            guard let event, readOnly else { return }
            let links = otherEntries.compactMap { entry in
                entry.eventID.map { DeviceCalendars.RecordLink(record: entry.id, eventID: $0, day: entry.day) }
            }
            guard !links.isEmpty else { return }
            let found = await Task.detached(priority: .utility) { DeviceCalendars.movedRecords(of: event, among: links) }.value
            if !Task.isCancelled { movedRecords = found }
        }
        .task(id: checkSystemPermission) {
            guard checkSystemPermission else { return }
            let allowed = await WorkoutNotifications.shared.isAuthorized()
            guard !Task.isCancelled else { return }
            systemAllowsReminders = allowed
            if allowed { permissionMessage = nil }
        }
        .task(id: permissionRequest) {
            guard let request = permissionRequest else { return }
            defer {
                if permissionRequest == request { permissionRequest = nil }
            }
            do {
                let allowed = try await WorkoutNotifications.shared.requestPermission()
                guard !Task.isCancelled, permissionRequest == request, canEnableReminder else { return }
                draft.reminderEnabled = allowed
                systemAllowsReminders = allowed
                permissionMessage = allowed ? nil : "알림이 꺼져 있어요. 앱의 스티커북에서는 언제든 기록할 수 있어요."
            } catch {
                guard !Task.isCancelled, permissionRequest == request else { return }
                permissionMessage = "알림 권한을 확인하지 못했어요. 스티커북에서 직접 기록하거나 다시 시도해 주세요."
            }
        }
    }

    private var editorForm: some View {
        Form {
            Section {
                TextField(inWorkoutArchive ? "운동 이름" : "일정 제목", text: $draft.title)
                    .font(.title3.weight(.semibold))
                    .padding(.vertical, 5)
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier("eventTitle")
                if !inWorkoutArchive {
                    Picker(selection: $draft.category) {
                        ForEach(EventCategory.allCases) { item in
                            Label(item.label, systemImage: item.symbol).tag(item)
                        }
                    } label: {
                        Label("분류", systemImage: "circle.grid.2x2")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.primary)
                    }
                    .tint(draft.category.tint)
                    .accessibilityIdentifier("eventCategory")
                }
            }
            if draft.category == .exercise { workoutSection }
            notesSection
            if event != nil { journalSection }
            Section("날짜 및 시간") {
                Toggle("종일", isOn: Binding(get: { draft.schedule.allDay }, set: { draft.schedule.setAllDay($0) }))
                    .accessibilityIdentifier("allDay")
                DatePicker("시작", selection: Binding(
                    get: { draft.schedule.start }, set: { draft.moveStart(to: $0) }
                ), displayedComponents: draft.schedule.allDay ? [.date] : [.date, .hourAndMinute])
                    .accessibilityIdentifier("eventStart")
                DatePicker("종료", selection: Binding(
                    get: { draft.schedule.displayEnd }, set: { draft.schedule.moveEnd(to: $0) }
                ), displayedComponents: draft.schedule.allDay ? [.date] : [.date, .hourAndMinute])
                    .accessibilityIdentifier("eventEnd")
                if draft.schedule.end <= draft.schedule.start {
                    Label(
                        draft.schedule.allDay ? "종료 날짜를 시작 날짜와 같거나 이후로 선택해 주세요."
                                        : "종료 시각을 시작 시각보다 늦게 선택해 주세요.",
                        systemImage: "exclamationmark.circle"
                    ).font(.footnote).foregroundStyle(.red)
                }
            }
            Section {
                TextField("장소", text: $draft.location)
                    .textContentType(.location)
                    .focused($focus, equals: .location)
                    .accessibilityIdentifier("eventLocation")
                Button {
                    focus = nil
                    showPlaces = true
                } label: { Label("지도에서 장소 선택", systemImage: "map") }
                .accessibilityIdentifier("eventPlacePicker")
            }
            if event != nil {
                Section {
                    Button("일정 삭제", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("deleteEvent")
                        .alert("이 일정을 삭제할까요?", isPresented: $confirmingDelete, presenting: event) { _ in
                            Button("취소", role: .cancel) {}
                            Button("삭제", role: .destructive, action: delete)
                        } message: { Text($0.deletionNotice(linkedRecords: linkedEntries.count)) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var journalSection: some View {
        Section("이 일정의 기록") {
            ForEach(linkedEntries + otherEntries.filter { movedRecords.contains($0.id) }) { entry in
                JournalEntryRow(entry: entry, showsDate: true, onOpen: onOpenJournal)
                    .accessibilityIdentifier("eventJournal-" + entry.id.uuidString)
            }
            if let onAddJournal {
                Button(action: onAddJournal) {
                    Label("기록 남기기", systemImage: "book.pages")
                }
                .accessibilityIdentifier("eventAddJournal")
            }
        }
    }

    private var notesSection: some View {
        Section("메모") {
            if let previous = AgendaLogic.previousNote(in: events, category: draft.category, title: draft.title,
                                                       before: draft.schedule.start, excluding: draftID) {
                DisclosureGroup(isExpanded: $previousExpanded) {
                    Text(previous.notes)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("previousNote")
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("지난 메모").font(.subheadline.weight(.semibold))
                            Text(previous.start, format: .dateTime.year().month().day())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(draft.category.tint)
                    }
                }
            }
            TextField("이번 일정에서 기억할 일", text: $draft.notes, axis: .vertical)
                .lineLimit(2...6)
                .focused($focus, equals: .notes)
                .accessibilityLabel("이번 메모")
                .accessibilityIdentifier("eventNotes")
                .id(Field.notes)
        }
    }

    private var workoutSection: some View {
        Section {
            if let metrics = draft.healthMetrics {
                LabeledContent("운동 종류", value: metrics.activityName)
            } else {
                WorkoutActivityPicker(selection: $draft.manualActivityName)
            }
            minuteField("목표 시간", text: $draft.goal, field: .goal, identifier: "workoutGoalMinutes")
            minuteField("실제 운동 시간", text: Binding(
                get: { draft.actual },
                set: { value in
                    if value != draft.actual {
                        draft.actual = value
                        draft.healthWorkoutID = nil
                        draft.healthMetrics = nil
                    }
                }
            ), field: .actual, identifier: "workoutActualMinutes")
            if !draft.validMinutes {
                Label("시간은 1~10,080분 사이의 정수로 입력해 주세요.", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.red)
            } else if let goal = draft.minutes(draft.goal), let actual = draft.minutes(draft.actual) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(actual >= goal ? "목표 달성 · \(actual)분 운동" : "목표까지 \(goal - actual)분",
                          systemImage: actual >= goal ? "checkmark.seal.fill" : "figure.run")
                        .font(.subheadline.weight(.semibold))
                    ProgressView(value: Double(min(actual, goal)), total: Double(goal))
                        .tint(EventCategory.exercise.tint)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.primary)
                .padding(.vertical, 3)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("workoutProgress")
            }
            Button {
                focus = nil
                showImport = true
            } label: {
                Label(draft.healthWorkoutID == nil ? "건강 앱에서 운동 가져오기" : "건강 앱 운동 다시 선택",
                      systemImage: "heart.text.square")
            }
            .accessibilityIdentifier("importWorkout")
            if let event, event.category == .exercise, event.start <= Date(), draft.schedule.start <= Date() {
                checkInMenu
            }
            if event?.fromHealthImport != true && !draft.schedule.allDay && savedCheckIn == nil && (canEnableReminder || draft.reminderEnabled) {
                Toggle(isOn: Binding(
                    get: { draft.reminderEnabled || permissionRequest != nil },
                    set: setReminder
                )) {
                    Label("운동 끝나면 한 번 알림", systemImage: "bell")
                }
                .accessibilityIdentifier("workoutReminder")
                if let reminderHint {
                    Text(reminderHint).font(.footnote).foregroundStyle(.secondary)
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("알림 설정 열기", destination: url)
                            .accessibilityIdentifier("workoutReminderSettings")
                    }
                }
            }
        } header: {
            Text("운동 기록")
        } footer: {
            if draft.checkIn != nil && draft.schedule.start > Date() {
                Text("시작을 미래로 옮기면 이 일정의 스티커가 지워져요.")
            }
            if draft.healthWorkoutID != nil {
                Text("건강 앱에서 가져온 \(draft.schedule.start, format: .dateTime.month().day()) 운동이에요. 일정 날짜를 바꾸면 건강 기록 연결이 해제됩니다.")
                    .accessibilityIdentifier("linkedWorkoutSource")
            }
        }
    }

    private var checkInMenu: some View {
        Menu {
            ForEach(WorkoutCheckIn.allCases) { result in
                Button {
                    draft.checkIn = result
                } label: {
                    Label(result.label, systemImage: draft.checkIn == result ? "checkmark" : result.symbol)
                }
                .accessibilityIdentifier("editCheckIn-" + result.rawValue)
            }
            if draft.checkIn != nil {
                Button("스티커 떼기", role: .destructive) { draft.checkIn = nil }
                    .accessibilityIdentifier("editCheckIn-clear")
            }
        } label: {
            LabeledContent {
                Text(draft.checkIn?.label ?? "선택하기")
            } label: {
                Label("운동 스티커", systemImage: draft.checkIn?.symbol ?? "sparkles")
                    .foregroundStyle(.primary)
            }
        }
        .accessibilityIdentifier("editWorkoutCheckIn")
    }

    private func setReminder(_ enabled: Bool) {
        permissionMessage = nil
        if enabled, canEnableReminder {
            permissionRequest = UUID()
        } else {
            permissionRequest = nil
            draft.reminderEnabled = false
        }
    }

    private func minuteField(_ label: String, text: Binding<String>, field: Field, identifier: String) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField("입력", text: text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($focus, equals: field)
                    .frame(maxWidth: 85)
                    .accessibilityLabel(label + ", 분")
                    .accessibilityIdentifier(identifier)
                Text("분").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        } label: { Text(label) }
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if focus != nil {
                    Button { focus = nil } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("키보드 닫기")
                    .accessibilityIdentifier("dismissEditorKeyboard")
                }
                Button(action: save) {
                    Text("저장").font(.headline).frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .disabled(!canSave)
                .accessibilityIdentifier("saveEvent")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(.regularMaterial)
    }

    private func externalDetails(_ value: DayEvent) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(value.title).font(.title2.bold()).textSelection(.enabled)
                    Label("연결된 캘린더 · 읽기 전용", systemImage: "link")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }
            Section("날짜 및 시간") {
                if value.allDay {
                    LabeledContent("종일", value: "하루 종일")
                    LabeledContent("시작") { Text(value.start, style: .date) }
                    if !Calendar.autoupdatingCurrent.isDate(value.start, inSameDayAs: draft.schedule.displayEnd) {
                        LabeledContent("종료") { Text(draft.schedule.displayEnd, style: .date) }
                    }
                } else {
                    LabeledContent("시작") { Text(value.start, format: .dateTime.month().day().weekday().hour().minute().year()) }
                    LabeledContent("종료") { Text(value.end, format: .dateTime.month().day().weekday().hour().minute().year()) }
                }
            }
            if !value.location.isEmpty {
                Section("장소") { Text(value.location).textSelection(.enabled) }
            }
            if !value.notes.isEmpty {
                Section("메모") { Text(value.notes).textSelection(.enabled) }
            }
            journalSection
        }
    }

    private func save() {
        guard !readOnly, canSave else { return }
        let value = DayEvent(
            id: draftID, title: cleanTitle, category: draft.category, start: draft.schedule.start, end: draft.schedule.end,
            allDay: draft.schedule.allDay, location: draft.location.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: draft.notes.trimmingCharacters(in: .whitespacesAndNewlines), workout: draft.workout,
            checkIn: savedCheckIn,
            checkInReminder: event?.fromHealthImport != true && draft.category == .exercise && !draft.schedule.allDay && draft.reminderEnabled ? true : nil,
            fromHealthImport: event?.fromHealthImport
        )
        apply { try onSave(value) }
    }

    private func delete() {
        guard !readOnly, let event else { return }
        apply { try onDelete(event) }
    }

    private func apply(_ change: () throws -> Void) {
        guard !isFinishing else { return }
        isFinishing = true
        do {
            try change()
            onClose()
        } catch {
            isFinishing = false
            errorMessage = error.localizedDescription
        }
    }
}
