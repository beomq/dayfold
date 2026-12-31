import SwiftUI

private struct JournalFields: Equatable {
    var subject = ""
    var note = ""
    var detail = ""
    var amount = ""
    var page = ""
    var settlement = ExpenseSettlementInput()

    init(_ entry: JournalEntry? = nil) {
        guard let entry else { return }
        subject = entry.subject
        note = entry.note
        detail = entry.detail
        amount = entry.amount.map(String.init) ?? ""
        page = entry.page.map(String.init) ?? ""
        settlement = ExpenseSettlementInput(entry: entry)
    }
}

extension JournalEntry {
    /// A linked pass keeps its lessons and the paid amount when the expense goes away.
    func deletionNotice(lessonTitle: String?) -> String {
        let unnamed = kind == .expense && subject.isEmpty && note.isEmpty
        let target = confirmationTarget(day, unnamed ? won(Decimal(amount ?? 0)) : displayTitle)
        guard kind == .expense else { return target + " 기록이 지워져요." }
        guard let lessonTitle else { return target + " 기록이 지워지고 가계부 합계에서도 빠져요." }
        return target + " 기록이 지워져 가계부 합계에서 빠지고, 이용권 " + confirmationName(lessonTitle) + "의 횟수와 결제 금액은 남아요."
    }
}

struct JournalEntryEditor: View {
    let entry: JournalEntry
    let isNew: Bool
    let events: [DayEvent]
    let entries: [JournalEntry]
    let onSave: (JournalEntry) throws -> Void
    let onDelete: (JournalEntry) throws -> Void
    let onClose: () -> Void
    let onDirtyChange: (Bool) -> Void
    let calendarRevision: Int
    let localEventsLoaded: Bool
    let lessonTitle: String?
    let fixesKind: Bool

    private typealias Field = JournalInputField
    private struct LinkedDayQuery: Equatable {
        let day: Date
        let revision: Int
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?
    @State private var draft: JournalEntry
    @State private var fields: JournalFields
    @State private var otherFields: [JournalKind: JournalFields] = [:]
    @State private var showsExpenseDetails: Bool
    @State private var fetchedEvents: (query: LinkedDayQuery, snapshot: DeviceCalendars.Snapshot)?
    @State private var discard = false
    @State private var delete = false
    @State private var error: String?
    @State private var finishing = false

    init(entry: JournalEntry, isNew: Bool, events: [DayEvent], entries: [JournalEntry],
         onSave: @escaping (JournalEntry) throws -> Void, onDelete: @escaping (JournalEntry) throws -> Void,
         onClose: @escaping () -> Void, onDirtyChange: @escaping (Bool) -> Void, calendarRevision: Int = 0,
         localEventsLoaded: Bool = true, fixesKind: Bool = false, lessonTitle: String? = nil) {
        self.entry = entry
        self.isNew = isNew
        self.events = events
        self.entries = entries
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose
        self.onDirtyChange = onDirtyChange
        self.calendarRevision = calendarRevision
        self.localEventsLoaded = localEventsLoaded
        self.lessonTitle = lessonTitle
        self.fixesKind = fixesKind
        _draft = State(initialValue: entry)
        _fields = State(initialValue: JournalFields(entry))
        _showsExpenseDetails = State(initialValue: !isNew || !entry.detail.isEmpty || !entry.note.isEmpty ||
                                    entry.eventID != nil || entry.starred || lessonTitle != nil)
    }

    private var dirty: Bool {
        draft != entry || fields != JournalFields(entry) || otherFields.values.contains { $0 != JournalFields() }
    }

    private var day: Date { Calendar.autoupdatingCurrent.startOfDay(for: draft.day) }
    private var savedSubject: String { fields.subject.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var linkedDayQuery: LinkedDayQuery {
        let instant = draft.kind == .expense ? (draft.payment?.paidAt ?? day) : day
        return LinkedDayQuery(day: Calendar.autoupdatingCurrent.startOfDay(for: instant), revision: calendarRevision)
    }

    private var savedEntry: JournalEntry? {
        var value = draft
        value.day = day
        value.subject = savedSubject
        value.note = fields.note.trimmingCharacters(in: .whitespacesAndNewlines)
        value.detail = [.interview, .expense].contains(value.kind)
            ? fields.detail.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        value.amount = value.kind == .expense ? positiveInt(fields.amount) : nil
        if value.kind == .expense, let original = value.payment {
            guard let total = value.amount,
                  let payment = fields.settlement.applying(to: original, total: total) else { return nil }
            value.payment = payment
        } else {
            value.payment = nil
        }
        value.page = value.kind == .reading ? positiveInt(fields.page) : nil
        if value.kind == .reading, !fields.page.isEmpty, value.page == nil { return nil }
        return value.isValid ? value : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    Section {
                        if !fixesKind { kindButtons }
                        kindFields
                    }
                    if draft.kind == .expense, draft.payment != nil {
                        ExpenseSettlementFields(split: $fields.settlement, total: positiveInt(fields.amount), focus: $focus)
                    }
                    Section {
                        if draft.kind == .expense {
                            paymentSuggestions
                            expenseDetailsToggle
                            if showsExpenseDetails {
                                expenseCategory
                                note("품목 또는 메모 (선택)")
                            }
                        }
                        if draft.kind != .expense || showsExpenseDetails {
                            recordDate
                            if let lessonTitle, draft.kind == .expense {
                                LabeledContent("연결된 이용권", value: lessonTitle)
                            }
                            eventMenu
                            Toggle(isOn: $draft.starred) {
                                Label("다시 보고 싶은 장면", systemImage: draft.starred ? "star.fill" : "star")
                            }
                            .accessibilityIdentifier("journalStar")
                        }
                    }
                    if !isNew {
                        Section {
                            Button("기록 삭제", role: .destructive) { delete = true }
                                .accessibilityIdentifier("journalDelete")
                                .alert("이 기록을 삭제할까요?", isPresented: $delete) {
                                    Button("취소", role: .cancel) {}
                                    Button("삭제", role: .destructive) { finish { try onDelete(entry) } }
                                } message: { Text(entry.deletionNotice(lessonTitle: lessonTitle)) }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                saveBar
            }
            .navigationTitle(draft.kind.archiveTitle + (isNew ? " 작성" : " 편집"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { if dirty { discard = true } else { onClose() } }
                        .alert("작성한 변경 사항을 버릴까요?", isPresented: $discard) {
                            Button("계속 작성", role: .cancel) {}
                            Button("변경 사항 버리기", role: .destructive, action: onClose)
                        }
                }
            }
            .alert("기록을 변경하지 못했어요", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("확인") { error = nil } } message: { Text(error ?? "") }
        }
        .tint(.dayfoldAccent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .onChange(of: dirty, initial: true) { _, value in onDirtyChange(value) }
        .interactiveDismissDisabled(dirty)
        .task(id: linkedDayQuery) { [query = linkedDayQuery] in await fetchLinkedDay(query) }
    }

    private var kindButtons: some View {
        let count = typeSize >= .accessibility3 ? 1 : (typeSize >= .xxxLarge ? 2 : 4)
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 6), count: count)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach([JournalKind.memo, .interview, .expense, .reading], id: \.self) { kind in
                let selected = kind == draft.kind
                Button { selectKind(kind) } label: {
                    Text(kind.title)
                        .font(.subheadline.weight(selected ? .bold : .regular))
                        .foregroundStyle(selected ? Color.dayfoldAccent : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Color.dayfoldAccent.opacity(0.12) : Color(uiColor: .tertiarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.dayfoldAccent, lineWidth: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(entry.payment?.fingerprint != nil && kind != .expense)
                .accessibilityIdentifier("journalKind-" + kind.rawValue)
            }
        }
    }

    @ViewBuilder private var kindFields: some View {
        switch draft.kind {
        case .memo:
            note("기억하고 싶은 한 줄")
            subject("제목 (선택)")
        case .interview:
            subject("회사 이름")
            suggestions
            note("받은 질문")
            TextField("다음 면접에서 보완할 점", text: $fields.detail, axis: .vertical)
                .lineLimit(1...5).focused($focus, equals: .detail)
                .accessibilityIdentifier("journalDetail")
        case .expense:
            numericField(isNew ? "지출 금액" : "총 결제 금액", unit: "원", text: $fields.amount,
                         field: .amount, id: "journalAmount")
            subject("사용처 (선택)")
        case .reading:
            subject("책 제목")
            suggestions
            numericField("읽은 쪽 (선택)", unit: "쪽", text: $fields.page, field: .page, id: "journalPage")
            if let page = previousReadingPage {
                Text("지난 기록은 \(page)쪽이에요.").font(.footnote).foregroundStyle(.secondary)
            }
            note("기억하고 싶은 문장 (선택)")
        }
    }

    private var expenseDetailsToggle: some View {
        Button {
            focus = nil
            showsExpenseDetails.toggle()
        } label: {
            HStack {
                Text("분류·메모 등 상세 입력")
                Spacer()
                if !showsExpenseDetails {
                    Text(day, format: .dateTime.month().day())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: showsExpenseDetails ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsExpenseDetails ? "펼쳐짐" : "접힘")
        .accessibilityHint("분류, 품목이나 메모, 날짜와 연결 일정을 확인합니다.")
        .accessibilityIdentifier("expenseDetailsToggle")
    }

    private var expenseCategory: some View {
        Picker("지출 분류", selection: $fields.detail) {
            Text("선택 안 함").tag("")
            ForEach(expenseCategories, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("journalExpenseCategory")
    }

    @ViewBuilder private var recordDate: some View {
        if draft.kind == .expense, let payment = draft.payment {
            DatePicker("결제 일시", selection: Binding(
                get: { payment.paidAt }, set: changePaymentTime
            ), displayedComponents: [.date, .hourAndMinute])
                .accessibilityIdentifier("expensePaidAt")
        } else {
            DatePicker("기록 날짜", selection: $draft.day, displayedComponents: .date)
                .accessibilityIdentifier("journalDay")
            if draft.kind == .expense {
                Button("결제 시각·정산 추가") { draft.addPaymentTime() }
                    .accessibilityIdentifier("expenseAddTime")
            }
        }
    }

    private var expenseCategories: [String] {
        let choices = ["식비", "카페", "교통", "쇼핑", "문화", "생활", "기타"]
        return fields.detail.isEmpty || choices.contains(fields.detail) ? choices : choices + [fields.detail]
    }

    private func selectKind(_ kind: JournalKind) {
        guard kind != draft.kind else { return }
        focus = nil
        otherFields[draft.kind] = fields
        fields = otherFields.removeValue(forKey: kind) ?? JournalFields()
        draft.kind = kind
        if kind == .expense, isNew, draft.payment == nil { draft.addPaymentTime() }
    }

    private func subject(_ prompt: String) -> some View {
        TextField(prompt, text: $fields.subject)
            .focused($focus, equals: .subject)
            .accessibilityIdentifier("journalSubject")
    }

    private func note(_ prompt: String) -> some View {
        TextField(prompt, text: $fields.note, axis: .vertical)
            .lineLimit(1...7).focused($focus, equals: .note)
            .accessibilityIdentifier("journalNote")
    }

    private func positiveInt(_ text: String) -> Int? {
        guard let value = journalWholeNumber(text), value > 0 else { return nil }
        return value
    }

    private func numericField(_ label: String, unit: String, text: Binding<String>, field: Field, id: String) -> some View {
        let isAmount = field == .amount
        // Format a resting amount while preserving the editable text and its cursor during input.
        let displayText = Binding<String>(get: {
            guard isAmount, focus != field, let value = journalWholeNumber(text.wrappedValue) else {
                return text.wrappedValue
            }
            return value.formatted(.number.locale(Locale(identifier: "ko_KR")))
        }, set: { text.wrappedValue = $0 })
        let prompt = isAmount ? Text("금액 입력").foregroundColor(.dayfoldAccent) : Text("입력")
        let input = HStack(spacing: 4) {
            TextField(label, text: displayText, prompt: prompt)
                .font(isAmount ? .title2.weight(.semibold) : .body)
                .keyboardType(.numberPad).monospacedDigit()
                .multilineTextAlignment(isAmount ? .leading : .trailing)
                .frame(maxWidth: isAmount ? .infinity : 140)
                .focused($focus, equals: field)
                .accessibilityLabel(isAmount ? "\(label), \(unit)" : label)
                .accessibilityIdentifier(id)
            Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        return VStack(alignment: .leading, spacing: 4) {
            if isAmount {
                if !isNew {
                    Text(label).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                input.frame(minHeight: 44)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            } else {
                LabeledContent(label) { input }
            }
            if !text.wrappedValue.isEmpty && positiveInt(text.wrappedValue) == nil {
                Text("1 이상의 정수로 입력해 주세요.").font(.footnote).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { focus = field }
    }

    private var pastEntries: [JournalEntry] {
        JournalEntry.history(in: entries, before: draft)
    }

    private var previousReadingPage: Int? {
        let book = savedSubject
        return pastEntries.first { $0.subject == book && $0.page != nil }?.page
    }

    @ViewBuilder private var suggestions: some View {
        var seen = Set<String>()
        let recent = pastEntries.filter { seen.insert($0.subject).inserted }.prefix(5)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.kind == .reading ? "최근 읽은 책" : "최근 면접 본 회사")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("journalSuggestions")
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(recent, id: \.id) { previous in
                            Button {
                                if draft.kind == .reading && savedSubject != previous.subject { fields.page = "" }
                                fields.subject = previous.subject
                                if focus == .subject { focus = draft.kind == .reading ? .page : .note }
                            } label: {
                                Text(previous.subject)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: 220, minHeight: 44, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .background(Color.dayfoldAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(previous.subject)
                            .accessibilityIdentifier("journalSuggestion-" + previous.id.uuidString)
                        }
                    }
                }
            }
        }
    }

    private var dayEvents: [DayEvent] {
        guard let bounds = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: linkedDayQuery.day) else { return [] }
        return availableEvents.filter { $0.start < bounds.end && $0.end > bounds.start }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private var availableEvents: [DayEvent] {
        let external = fetchedEvents.flatMap { $0.query == linkedDayQuery ? $0.snapshot.events : nil } ?? []
        return events.filter { !$0.external } + external
    }

    private var canMatchPayments: Bool {
        localEventsLoaded && fetchedEvents?.query == linkedDayQuery && fetchedEvents?.snapshot.isComplete == true
    }

    private func fetchLinkedDay(_ query: LinkedDayQuery) async {
        guard let bounds = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: query.day) else { return }
        // A payment just after midnight can still belong to an appointment the night before.
        let found = await Task.detached(priority: .utility) {
            DeviceCalendars.snapshot(from: bounds.start.addingTimeInterval(-1801), to: bounds.end.addingTimeInterval(1801))
        }.value
        guard !Task.isCancelled else { return }
        fetchedEvents = (query, found)
    }

    private func changePaymentTime(_ date: Date) {
        guard draft.payment?.paidAt != date else { return }
        draft.payment?.paidAt = date
        draft.day = date
        if draft.payment?.suggestionsDismissed == false {
            draft.eventID = nil
            draft.eventTitle = nil
        }
    }

    private func selectEvent(_ event: DayEvent?) {
        if draft.kind == .expense, draft.payment != nil {
            draft.setPaymentEvent(event)
            if event != nil { showsExpenseDetails = true }
        } else {
            draft.eventID = event?.id
            draft.eventTitle = event?.title
        }
    }

    @ViewBuilder private var paymentSuggestions: some View {
        if let value = savedEntry, value.payment != nil, value.eventID == nil,
           canMatchPayments {
            let available = availableEvents
            let matched = PaymentMatching.autoLink(value, events: available)
            if let title = matched.eventTitle, matched.eventID != nil {
                Label("저장하면 ‘" + title + "’에 연결돼요.", systemImage: "calendar")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("연결하지 않기") { selectEvent(nil) }
                    .accessibilityIdentifier("expenseSkipSuggestion")
            } else {
                let candidates = PaymentMatching.candidates(for: value, events: available)
                if !candidates.isEmpty {
                    Text("결제 시각과 가까운 약속에 연결할까요?")
                        .font(.subheadline.weight(.semibold))
                    ForEach(candidates) { event in
                        Button {
                            selectEvent(event)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.title)
                                    Text(event.start, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "calendar.badge.plus") }
                        }
                        .accessibilityIdentifier("expenseLinkSuggestion-" + event.id)
                    }
                    Button("건너뛰기") { selectEvent(nil) }
                        .accessibilityIdentifier("expenseSkipSuggestion")
                }
            }
        }
    }

    private var eventMenu: some View {
        let options = dayEvents
        let linkedName = options.first { $0.id == draft.eventID }?.title ?? draft.eventTitle
        return Menu {
            Button("연결 안 함") { selectEvent(nil) }
            ForEach(options) { event in
                Button {
                    selectEvent(event)
                } label: {
                    if event.allDay { Text("\(event.title) · 종일") }
                    else { Text("\(event.title) · \(event.start, format: .dateTime.hour().minute())") }
                }
            }
        } label: {
            LabeledContent("연결 일정") {
                if let linkedName { Text(linkedName) }
                else if !options.isEmpty { Text("선택 안 함") }
                else { Text(fetchedEvents?.query == linkedDayQuery ? "이날 일정 없음" : "일정 확인 중") }
            }
        }
        .disabled(options.isEmpty && draft.eventID == nil)
        .accessibilityIdentifier("journalEventLink")
    }

    private var awaitsPaymentCalendar: Bool {
        draft.kind == .expense && draft.payment?.suggestionsDismissed == false &&
            draft.eventID == nil && fetchedEvents?.query != linkedDayQuery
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
                    .accessibilityIdentifier("journalDismissKeyboard")
                }
                Button {
                    guard let value = savedEntry else { return }
                    let result = value.kind == .expense && canMatchPayments ? PaymentMatching.autoLink(value, events: availableEvents) : value
                    finish { try onSave(result) }
                } label: {
                    Text("저장").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .disabled(savedEntry == nil || finishing || awaitsPaymentCalendar)
                .accessibilityIdentifier("journalSave")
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
            self.error = error.localizedDescription
        }
    }
}
