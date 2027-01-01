import SwiftUI

private let journalLocale = Locale(identifier: "ko_KR")

func won(_ amount: Decimal) -> String {
    amount.formatted(.number.locale(journalLocale)) + "원"
}

func compactCalendarWon(_ amount: Decimal) -> String {
    guard amount >= 10_000 else {
        return amount.formatted(.number.locale(journalLocale))
    }
    var value = amount
    var unit = ""
    for name in ["만", "억", "조", "경", "해", "자", "양", "구", "간"] {
        guard value >= 10_000 else { break }
        value /= 10_000
        unit = name
    }
    // Keep the cell short without rounding a payment up to the next Korean unit.
    let fractionDigits = value < 100 ? 1 : 0
    let number = value.formatted(.number.locale(journalLocale).grouping(.never)
        .precision(.fractionLength(0...fractionDigits)).rounded(rule: .towardZero))
    return number + unit
}

extension JournalKind {
    var archiveTitle: String { self == .memo ? title : title + " 기록" }
}

private extension JournalKind {
    static let libraryOrder: [Self] = [.reading, .interview, .expense, .memo]

    var journalGlyph: String {
        switch self {
        case .interview: "person.2"
        case .expense: "creditcard"
        case .reading: "book"
        case .memo: "note.text"
        }
    }

    var journalTint: Color {
        switch self {
        case .interview: .indigo
        case .expense: .orange
        case .reading: .teal
        case .memo: .dayfoldAccent
        }
    }

    var archiveSearchPrompt: String {
        switch self {
        case .reading: "책 제목, 문장 검색"
        case .interview: "회사, 면접 질문 검색"
        case .expense: "사용처, 품목, 분류 검색"
        case .memo: "메모 내용 검색"
        }
    }

    var emptyArchiveTitle: String {
        switch self {
        case .reading: "아직 독서 기록이 없어요"
        case .interview: "아직 면접 기록이 없어요"
        case .expense: "선택한 달에 지출 기록이 없어요"
        case .memo: "아직 메모가 없어요"
        }
    }
}

extension JournalEntry {
    var displayTitle: String {
        if !subject.isEmpty { return subject }
        return note.split(whereSeparator: \.isNewline).first.map(String.init) ?? kind.title
    }

    func matches(query: String) -> Bool {
        let fields = [kind.title, subject, detail, note, eventTitle ?? ""]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            fields.contains { $0.localizedCaseInsensitiveContains(String(word)) }
        }
    }
}

private extension JournalEntry {
    var expenseCategory: String { detail.isEmpty ? "미분류" : detail }
}

struct ExpenseTotals {
    var paid: Decimal = 0
    var personal: Decimal = 0
    var outstanding: Decimal = 0
    var categories: [String: Decimal] = [:]

    init(_ entries: [JournalEntry]) {
        for entry in entries where entry.kind == .expense {
            paid += Decimal(entry.amount ?? 0)
            personal += Decimal(entry.personalExpense)
            outstanding += Decimal(entry.outstandingReimbursement)
            categories[entry.expenseCategory, default: 0] += Decimal(entry.personalExpense)
        }
    }
}

struct JournalEntryRow: View {
    enum ExpenseStyle { case paid, personalWithSettlement, calendar }

    let entry: JournalEntry
    var showsDate = false
    var expenseStyle: ExpenseStyle = .paid
    let onOpen: (JournalEntry) -> Void

    private var rowAmounts: (primary: String?, detail: String?) {
        if entry.kind == .reading { return (entry.page.map { "\($0)쪽" }, nil) }
        guard entry.kind == .expense, let amount = entry.amount else { return (nil, nil) }
        let personal = won(Decimal(entry.personalExpense))
        if expenseStyle == .calendar { return (personal, nil) }
        let paid = won(Decimal(amount))
        guard entry.personalExpense < amount else {
            return (expenseStyle == .personalWithSettlement ? "내 지출 " + personal : paid, nil)
        }
        let paidLabel = "총 결제 " + paid
        let balance = entry.outstandingReimbursement == 0 ? "정산 완료" : "받을 돈 " + won(Decimal(entry.outstandingReimbursement))
        if expenseStyle == .personalWithSettlement { return ("내 지출 " + personal, paidLabel + " · " + balance) }
        return (paidLabel, "내 몫 " + personal + " · " + balance)
    }

    private var rowTitle: String? {
        guard entry.kind == .expense, entry.subject.isEmpty, entry.note.isEmpty else { return entry.displayTitle }
        guard expenseStyle == .calendar else { return nil }
        return entry.detail.isEmpty ? "사용처 미입력" : entry.detail
    }

    var body: some View {
        let date = entry.day.formatted(.dateTime.locale(journalLocale).year().month().day())
        let title = rowTitle
        let preview = entry.subject.isEmpty ? "" : entry.note
        let amounts = rowAmounts
        let time = entry.payment?.paidAt.formatted(.dateTime.locale(journalLocale).hour().minute())
        let spokenSummary = expenseStyle == .calendar
            ? [title, amounts.primary.map { "내 지출 " + $0 }, time, date, entry.kind.title]
            : [date, entry.kind.title, time, title, amounts.primary]
        let metadata = HStack(spacing: 4) {
            if expenseStyle != .calendar { Text(entry.kind.title) }
            if entry.starred { Image(systemName: "star.fill").foregroundStyle(.orange) }
            if showsDate { Text(date) }
            if let time { Text(time).monospacedDigit() }
        }
        .font(.caption).foregroundStyle(.secondary)
        let spokenParts: [String?] = spokenSummary + [amounts.detail, preview, entry.eventTitle, entry.starred ? "별표" : nil]
        let spokenLabel: String = spokenParts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        Button { onOpen(entry) } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: entry.kind.journalGlyph)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(entry.kind.journalTint)
                    .frame(width: 34, height: 34)
                    .background(entry.kind.journalTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    if expenseStyle == .calendar, let metric = amounts.primary {
                        let merchant = VStack(alignment: .leading, spacing: 3) {
                            if let title { Text(title).font(.headline).lineLimit(2) }
                            if time != nil || entry.starred || showsDate { metadata }
                        }
                        let amount = Text(verbatim: metric)
                            .font(.headline).monospacedDigit()
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 8) {
                                merchant.fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 0)
                                VStack(alignment: .trailing, spacing: 3) {
                                    amount
                                    Text("내 지출").font(.caption).foregroundStyle(.secondary)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                merchant
                                Text("내 지출").font(.caption).foregroundStyle(.secondary)
                                amount.fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else {
                        metadata
                        if let title { Text(title).font(.subheadline.weight(.semibold)).lineLimit(2) }
                        if let metric = amounts.primary { Text(metric).font(.subheadline.weight(.semibold)).monospacedDigit() }
                    }
                    if let detail = amounts.detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                    if !preview.isEmpty { Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    if let title = entry.eventTitle, !title.isEmpty {
                        Label(title, systemImage: "calendar").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if expenseStyle != .calendar { Spacer(minLength: 1) }
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint("기록을 열어 수정합니다.")
        .accessibilityIdentifier("journalEntry-" + entry.id.uuidString)
    }
}

struct JournalKindMenuItems: View {
    let onAdd: (JournalKind) -> Void

    var body: some View {
        ForEach(JournalKind.libraryOrder) { kind in
            Button { onAdd(kind) } label: {
                Label(kind.archiveTitle, systemImage: kind.journalGlyph)
            }
            .accessibilityIdentifier("journalQuickAdd-" + kind.rawValue)
        }
    }
}

enum RecordLibrary: String, CaseIterable, Identifiable {
    case workout, activity, lessons, reading, interview, expense, payments, places, memo, all

    var id: Self { self }
    var journalKind: JournalKind? {
        switch self {
        case .reading: .reading
        case .interview: .interview
        case .expense: .expense
        case .memo: .memo
        case .workout, .activity, .lessons, .payments, .places, .all: nil
        }
    }

    var title: String {
        switch self {
        case .workout: "운동 기록"
        case .activity: "루틴·활동 체크"
        case .lessons: "레슨 이용권"
        case .expense: "월별 지출 분석"
        case .payments: "전체 결제 내역"
        case .places: "가고 싶은 곳"
        case .all: "전체 생활 기록"
        case .reading, .interview, .memo: journalKind?.archiveTitle ?? ""
        }
    }

    fileprivate var icon: String {
        switch self {
        case .workout: EventCategory.exercise.symbol
        case .activity: "checklist"
        case .lessons: "ticket"
        case .expense: "chart.bar.fill"
        case .payments: "creditcard"
        case .places: "mappin.and.ellipse"
        case .all: "archivebox"
        case .reading, .interview, .memo: journalKind?.journalGlyph ?? "note.text"
        }
    }

    fileprivate var tint: Color {
        switch self {
        case .workout: EventCategory.exercise.tint
        case .activity: .teal
        case .lessons: .indigo
        case .payments: JournalKind.expense.journalTint
        case .places: .cyan
        default: journalKind?.journalTint ?? .secondary
        }
    }

    fileprivate var subtitle: String? {
        switch self {
        case .expense: "분류별 합계 · 받을 돈"
        case .payments: "카드 문자 가져오기 · 약속 연결"
        case .all: "독서·면접·지출·메모"
        default: nil
        }
    }
}

struct RecordLibraryIndex: View {
    let onOpen: (RecordLibrary) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("활동") {
                    row(.activity)
                    row(.workout)
                    row(.reading)
                    row(.lessons)
                }
                Section("가계부") {
                    row(.expense)
                    row(.payments)
                }
                Section("생활 기록과 장소") {
                    row(.interview)
                    row(.memo)
                    row(.places)
                    row(.all)
                }
            }
            .accessibilityIdentifier("recordCatalogList")
            .navigationTitle("기록 목록")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }.accessibilityIdentifier("recordCatalogClose")
                }
            }
        }
    }

    private func row(_ library: RecordLibrary) -> some View {
        Button { onOpen(library) } label: {
            HStack(spacing: 12) {
                Image(systemName: library.icon)
                    .font(.body.weight(.medium)).foregroundStyle(library.tint)
                    .frame(width: 32, height: 32)
                    .background(library.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(library.title).foregroundStyle(.primary)
                    if let subtitle = library.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("recordIndex-" + library.rawValue)
    }
}

struct JournalArchive: View {
    let entries: [JournalEntry]
    let fixedKind: JournalKind?
    let onAdd: (JournalKind, Date, String?) -> Void
    let onPayments: () -> Void
    let onOpen: (JournalEntry) -> Void
    private let selectedDay: Date
    @Environment(\.dismiss) private var dismiss
    @State private var filterKind: JournalKind?
    @State private var subjectFilter: String?
    @State private var query = ""
    @State private var month: Date

    init(entries: [JournalEntry], day: Date, fixedKind: JournalKind? = nil,
         onAdd: @escaping (JournalKind, Date, String?) -> Void = { _, _, _ in }, onPayments: @escaping () -> Void = {},
         onOpen: @escaping (JournalEntry) -> Void) {
        self.entries = entries
        self.selectedDay = day
        self.fixedKind = fixedKind
        self.onAdd = onAdd
        self.onPayments = onPayments
        self.onOpen = onOpen
        _month = State(initialValue: agendaCalendar.dateInterval(of: .month, for: day)?.start ?? day)
    }

    private var kind: JournalKind? { fixedKind ?? filterKind }
    private var calendar: Calendar { agendaCalendar }
    private var newEntryDay: Date {
        guard fixedKind == .expense, !calendar.isDate(selectedDay, equalTo: month, toGranularity: .month)
        else { return selectedDay }
        return month
    }
    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var monthlyExpenses: [JournalEntry] {
        entries.filter { $0.kind == .expense && calendar.isDate($0.day, equalTo: month, toGranularity: .month) }
    }
    private var subjects: [String] {
        Set(entries.filter { $0.kind == kind }.map(\.subject).filter { !$0.isEmpty })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func includesSelection(_ entry: JournalEntry) -> Bool {
        guard kind == nil || entry.kind == kind else { return false }
        if kind == .expense, !hasQuery, !calendar.isDate(entry.day, equalTo: month, toGranularity: .month) {
            return false
        }
        guard let subjectFilter else { return true }
        return (entry.kind == .expense ? entry.expenseCategory : entry.subject) == subjectFilter
    }

    private var selectedFilterExists: Bool {
        subjectFilter == nil || entries.contains(where: includesSelection)
    }

    private var matchingEntries: [JournalEntry] {
        entries.filter { entry in
            includesSelection(entry) && (!hasQuery || entry.matches(query: query))
        }.sorted { ($0.payment?.paidAt ?? $0.createdAt) > ($1.payment?.paidAt ?? $1.createdAt) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if fixedKind == nil {
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                kindButton(nil)
                                ForEach(JournalKind.allCases) { kindButton($0) }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    } else if fixedKind == .expense {
                        Button(action: onPayments) {
                            Label(RecordLibrary.payments.title, systemImage: "creditcard")
                        }
                        .accessibilityIdentifier("archivePayments")
                    }
                    if kind == .interview || kind == .reading, !subjects.isEmpty {
                        subjectPicker
                    }
                }
                if kind == .expense, !hasQuery {
                    expenseSummary
                } else if kind == .expense, subjectFilter != nil {
                    Button("모든 지출 분류 보기") { subjectFilter = nil }
                }
                let byDay = Dictionary(grouping: matchingEntries) { calendar.startOfDay(for: $0.day) }
                if byDay.isEmpty {
                    Section {
                        if hasQuery {
                            ContentUnavailableView("검색된 기록이 없어요", systemImage: "magnifyingglass")
                        } else if let fixedKind, subjectFilter == nil {
                            ContentUnavailableView(fixedKind.emptyArchiveTitle, systemImage: fixedKind.journalGlyph)
                        } else {
                            Text(kind == .expense ? "이 조건에 맞는 지출이 없어요." : "아직 기록이 없어요.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    ForEach(byDay.keys.sorted(by: >), id: \.self) { date in
                        Section {
                            ForEach(byDay[date] ?? [], id: \.id) { entry in
                                JournalEntryRow(entry: entry, expenseStyle: kind == .expense ? .personalWithSettlement : .paid, onOpen: onOpen)
                            }
                        } header: {
                            Text(date, format: .dateTime.locale(journalLocale).year().month().day().weekday())
                        }
                    }
                }
            }
            .accessibilityIdentifier("journalArchiveList")
            .onChange(of: selectedFilterExists, initial: true) { _, exists in
                if !exists { subjectFilter = nil }
            }
            .navigationTitle(fixedKind == .expense ? RecordLibrary.expense.title : fixedKind?.archiveTitle ?? RecordLibrary.all.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: fixedKind?.archiveSearchPrompt ?? "회사, 책, 일정, 기록 내용")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                if let fixedKind {
                    ToolbarItem(placement: .primaryAction) {
                        Button { onAdd(fixedKind, newEntryDay, subjectFilter) } label: {
                            Label("추가", systemImage: "plus").labelStyle(.titleAndIcon)
                        }
                        .accessibilityLabel(fixedKind.archiveTitle + " 추가")
                        .accessibilityIdentifier("archiveAdd-" + fixedKind.rawValue)
                    }
                }
            }
        }
    }

    private func kindButton(_ value: JournalKind?) -> some View {
        let selected = kind == value
        return Button {
            filterKind = value
            subjectFilter = nil
        } label: {
            Text(value?.title ?? "전체")
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(selected ? Color.dayfoldAccent : .secondary)
                .background(selected ? Color.dayfoldAccent.opacity(0.12) : .clear, in: Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("journalFilter-" + (value?.rawValue ?? "all"))
    }

    private var subjectPicker: some View {
        let label = kind == .interview ? "회사" : "책"
        return Picker(label, selection: $subjectFilter) {
            Text("전체").tag(String?.none)
            ForEach(subjects, id: \.self) { Text($0).tag(Optional($0)) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("journalSubjectFilter")
    }

    private var expenseSummary: some View {
        let totals = ExpenseTotals(monthlyExpenses)
        return Section {
            HStack {
                monthButton(-1)
                Spacer()
                Text(month, format: .dateTime.locale(journalLocale).year().month())
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                monthButton(1)
            }
            HStack {
                Text("내 지출")
                Spacer()
                Text(won(totals.personal)).font(.title3.bold()).monospacedDigit()
                    .accessibilityIdentifier("journalExpenseTotal")
            }
            LabeledContent("결제 총액", value: won(totals.paid))
                .monospacedDigit().accessibilityIdentifier("expenseMonthPaid")
            LabeledContent("받을 돈", value: won(totals.outstanding))
                .monospacedDigit().accessibilityIdentifier("expenseMonthOutstanding")
            if !totals.categories.isEmpty {
                Text("분류별 내 지출").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            }
            if let subjectFilter {
                Button("\(subjectFilter) 필터 해제") { self.subjectFilter = nil }
            }
            ForEach(totals.categories.keys.sorted(), id: \.self) { category in
                Button {
                    subjectFilter = subjectFilter == category ? nil : category
                } label: {
                    HStack {
                        Text(category)
                        Spacer()
                        Text(won(totals.categories[category] ?? 0)).monospacedDigit()
                        if subjectFilter == category { Image(systemName: "checkmark") }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("이 분류의 지출을 표시합니다.")
                .accessibilityAddTraits(subjectFilter == category ? .isSelected : [])
            }
        } header: { Text("월별 지출") }
    }

    private func monthButton(_ offset: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: offset, to: month) {
                month = next
            }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Color.dayfoldAccent)
        .accessibilityLabel(offset < 0 ? "이전 달" : "다음 달")
        .accessibilityIdentifier(offset < 0 ? "journalPreviousMonth" : "journalNextMonth")
    }
}
