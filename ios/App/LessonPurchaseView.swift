import SwiftUI

private enum LessonPaymentMode: String, CaseIterable {
    case none = "결제 기록 안 함"
    case new = "새 지출 기록"
    case existing = "기존 지출 연결"
}

struct LessonPurchaseView: View {
    let pass: LessonPass?
    let passes: [LessonPass]
    let entries: [JournalEntry]
    let onSaved: (UUID) -> Void
    let onDirtyChange: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newPassID = UUID()
    @State private var purchaseID = UUID()
    @State private var title = ""
    @State private var count = ""
    @State private var used = ""
    @State private var showOnWorkoutCalendar = false
    @State private var amount = ""
    @State private var date: Date
    @State private var initialDate: Date
    @State private var paymentMode = LessonPaymentMode.none
    @State private var expenseID: UUID?
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @State private var isSaving = false
    @FocusState private var focused: Field?
    private enum Field { case title, count, used, amount }

    init(pass: LessonPass?, passes: [LessonPass], entries: [JournalEntry],
         onSaved: @escaping (UUID) -> Void, onDirtyChange: @escaping (Bool) -> Void) {
        self.pass = pass
        self.passes = passes
        self.entries = entries
        self.onSaved = onSaved
        self.onDirtyChange = onDirtyChange
        let now = Date()
        _date = State(initialValue: now)
        _initialDate = State(initialValue: now)
    }

    private var initialUsed: Int? { used.isEmpty ? 0 : journalWholeNumber(used) }
    private var passTitle: String { pass?.title ?? title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var availableExpenses: [JournalEntry] {
        let linked = Set(passes.flatMap { $0.purchases.compactMap(\.expenseID) })
        return entries.filter { $0.kind == .expense && !linked.contains($0.id) }
            .sorted { ($0.day, $0.payment?.paidAt ?? $0.createdAt) > ($1.day, $1.payment?.paidAt ?? $1.createdAt) }
    }

    private var selectedExpense: JournalEntry? { availableExpenses.first { $0.id == expenseID } }

    private var payment: LessonPayment? {
        switch paymentMode {
        case .none: return LessonPayment.none
        case .new:
            guard let value = journalWholeNumber(amount), value > 0 else { return nil }
            return .newExpense(value)
        case .existing:
            guard let selectedExpense else { return nil }
            return .existingExpense(selectedExpense.id)
        }
    }

    private var dirty: Bool {
        !title.isEmpty || !count.isEmpty || !used.isEmpty || !amount.isEmpty ||
            date != initialDate || paymentMode != .none || expenseID != nil || showOnWorkoutCalendar
    }

    private var validCounts: Bool {
        guard let purchased = journalWholeNumber(count), purchased > 0, let initialUsed else { return false }
        return (0...purchased).contains(initialUsed) && purchased <= Int.max - (pass?.total ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("이용권") {
                    if let pass {
                        LabeledContent("이름", value: pass.title)
                        LabeledContent("현재 남은 횟수", value: "\(pass.remaining)회")
                    } else {
                        TextField("이용권 이름 (예: PT)", text: $title)
                            .focused($focused, equals: .title).submitLabel(.next)
                            .onSubmit { focused = .count }
                            .accessibilityIdentifier("lessonTitle")
                    }
                    numberField(pass == nil ? "구매한 횟수" : "추가할 횟수", text: $count,
                                unit: "회", field: .count, placeholder: "30", identifier: "lessonCount")
                    if pass == nil {
                        numberField("이미 사용한 횟수", text: $used, unit: "회", field: .used,
                                    placeholder: "0", identifier: "lessonInitialUsed")
                    }
                    if !count.isEmpty, !validCounts {
                        Text("구매한 횟수는 1회 이상이고, 사용한 횟수는 구매한 횟수 이하여야 해요.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    DatePicker(pass == nil ? "등록일" : "연장일", selection: $date,
                               displayedComponents: .date)
                        .accessibilityIdentifier("lessonPurchaseDate")
                    if pass == nil {
                        Toggle("운동 달력에 표시", isOn: $showOnWorkoutCalendar)
                            .accessibilityIdentifier("lessonRegisterWorkoutCalendar")
                    }
                }
                Section("가계부") {
                    Picker("결제 기록", selection: $paymentMode) {
                        ForEach(LessonPaymentMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("lessonPaymentMode")
                    if paymentMode == .new {
                        numberField("결제액", text: $amount, unit: "원", field: .amount,
                                    placeholder: "0", identifier: "lessonAmount")
                    } else if paymentMode == .existing {
                        NavigationLink {
                            LessonExpensePicker(entries: availableExpenses, selectedID: $expenseID)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(selectedExpense?.displayTitle ?? "지출 선택")
                                if let selectedExpense, let amount = selectedExpense.amount {
                                    Text(won(Decimal(amount))).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("lessonPickExpense")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(pass == nil ? "이용권 등록" : "이용권 연장")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        if dirty { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", action: save)
                        .disabled(isSaving || passTitle.isEmpty || !validCounts || payment == nil)
                        .accessibilityIdentifier("lessonSavePurchase")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("키보드 닫기") { focused = nil }
                        .accessibilityIdentifier("lessonDismissKeyboard")
                }
            }
            .confirmationDialog("작성한 이용권 정보를 버릴까요?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("변경 사항 버리기", role: .destructive) { dismiss() }
                Button("계속 작성", role: .cancel) {}
            }
            .alert("이용권을 저장하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
        .interactiveDismissDisabled(dirty)
        .onChange(of: dirty) { _, value in onDirtyChange(value) }
    }

    private func numberField(_ label: String, text: Binding<String>, unit: String, field: Field,
                             placeholder: String, identifier: String) -> some View {
        HStack(spacing: 6) {
            Text(label).accessibilityHidden(true)
            Spacer(minLength: 8)
            TextField(placeholder, text: text)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                .focused($focused, equals: field)
                .accessibilityLabel(label).accessibilityIdentifier(identifier)
            Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .monospacedDigit()
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focused = field })
    }

    private func save() {
        guard !isSaving, !passTitle.isEmpty, validCounts, let count = journalWholeNumber(count),
              let initialUsed, let payment else { return }
        isSaving = true
        let id = pass?.id ?? newPassID
        do {
            try JournalStore.purchaseLessons(passID: id, title: passTitle, creating: pass == nil,
                                             purchaseID: purchaseID, date: date, count: count,
                                             payment: payment, initialUsed: initialUsed,
                                             showOnWorkoutCalendar: showOnWorkoutCalendar)
            onSaved(id)
        } catch {
            isSaving = false
            errorMessage = error.localizedDescription
        }
    }
}

private struct LessonExpensePicker: View {
    let entries: [JournalEntry]
    @Binding var selectedID: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let matches = entries.filter { $0.matches(query: query) ||
            ($0.amount.map { won(Decimal($0)).contains(query) || String($0).contains(query) } ?? false) }
        List(matches) { entry in
            Button {
                selectedID = entry.id
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.displayTitle).foregroundStyle(.primary)
                        Text(entry.day, format: .dateTime.locale(Locale(identifier: "ko_KR")).year().month().day())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let amount = entry.amount { Text(won(Decimal(amount))).foregroundStyle(.primary).monospacedDigit() }
                    if selectedID == entry.id { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lessonExpense-" + entry.id.uuidString)
        }
        .overlay {
            if matches.isEmpty {
                ContentUnavailableView(query.isEmpty ? "연결할 지출이 없어요" : "검색된 지출이 없어요",
                                       systemImage: query.isEmpty ? "creditcard" : "magnifyingglass")
            }
        }
        .navigationTitle("지출 선택")
        .searchable(text: $query, prompt: "사용처, 품목, 금액 검색")
    }
}
