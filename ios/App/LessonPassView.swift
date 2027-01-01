import SwiftUI

private func lessonDate(_ date: Date) -> String {
    date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday())
}

private func sessionDate(_ date: Date) -> String {
    date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day().weekday().hour().minute())
}

extension LessonPass {
    func chargeNotice(for session: LessonSession) -> String {
        sessionDate(session.date) + " 수업을 결석으로 기록하고, 남은 횟수가 \(remaining)회에서 \(remaining - 1)회로 줄어요."
    }
}

extension LessonStatus {
    var lessonTitle: String {
        switch self {
        case .scheduled: "수업 예정"
        case .attended: "출석"
        case .chargedAbsence: "결석 · 1회 차감"
        case .cancelled: "수업 취소"
        }
    }
}

private struct LessonSummaryRow: View {
    let pass: LessonPass

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pass.title).font(.headline).foregroundStyle(.primary)
                Text("총 \(pass.total)회 중 \(pass.used)회 사용")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text("\(pass.remaining)회 남음").font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.dayfoldAccent).monospacedDigit()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle())
    }
}

private enum LessonForm: Identifiable {
    case purchase(LessonPass?)
    case schedule(LessonPass, LessonSession?)

    var id: String {
        switch self {
        case let .purchase(pass): "purchase-" + (pass?.id.uuidString ?? "new")
        case let .schedule(pass, session): "schedule-" + (session?.id.uuidString ?? pass.id.uuidString)
        }
    }
}

struct LessonPassLibrary: View {
    let passes: [LessonPass]
    let entries: [JournalEntry]
    let onChange: () -> Void
    let onDirtyChange: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID]
    @State private var form: LessonForm?
    @State private var newPassID: UUID?

    init(initialPassID: UUID?, passes: [LessonPass], entries: [JournalEntry],
         onChange: @escaping () -> Void, onDirtyChange: @escaping (Bool) -> Void = { _ in }) {
        self.passes = passes
        self.entries = entries
        self.onChange = onChange
        self.onDirtyChange = onDirtyChange
        _path = State(initialValue: initialPassID.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            List(passes) { pass in
                Button { path.append(pass.id) } label: { LessonSummaryRow(pass: pass) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lessonRow-" + pass.id.uuidString)
            }
            .overlay {
                if passes.isEmpty {
                    ContentUnavailableView("등록한 이용권이 없어요", systemImage: "ticket",
                                           description: Text("＋로 PT나 레슨의 횟수를 등록하세요."))
                }
            }
            .navigationTitle("레슨 이용권")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .primaryAction) {
                    Button { form = .purchase(nil) } label: { Label("이용권 등록", systemImage: "plus") }
                        .accessibilityIdentifier("lessonAddPass")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let pass = passes.first(where: { $0.id == id }) {
                    LessonDetail(pass: pass, entries: entries, onRenew: { form = .purchase(pass) },
                                 onSchedule: { form = .schedule(pass, $0) }, onChange: onChange)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { closeButton } }
                }
            }
        }
        .accessibilityHidden(form != nil)
        .sheet(item: $form, onDismiss: {
            if let newPassID {
                path = [newPassID]
                self.newPassID = nil
            }
            onDirtyChange(false)
        }) { target in
            switch target {
            case let .purchase(pass):
                LessonPurchaseView(pass: pass, passes: passes, entries: entries, onSaved: { id in
                    onChange()
                    if pass == nil { newPassID = id }
                    form = nil
                }, onDirtyChange: onDirtyChange)
            case let .schedule(pass, session):
                LessonScheduleForm(pass: pass, original: session, onSaved: {
                    onChange()
                    form = nil
                }, onDirtyChange: onDirtyChange)
            }
        }
        .environment(\.locale, Locale(identifier: "ko_KR"))
    }

    private var closeButton: some View {
        Button("닫기") { dismiss() }.accessibilityIdentifier("lessonClose")
    }
}

private struct LessonDetail: View {
    let pass: LessonPass
    let entries: [JournalEntry]
    let onRenew: () -> Void
    let onSchedule: (LessonSession?) -> Void
    let onChange: () -> Void

    @State private var confirmCharge: LessonSession?
    @State private var errorMessage: String?

    private var pending: [LessonSession] {
        pass.sessions.filter { $0.status == .scheduled }.sorted { $0.date < $1.date }
    }

    private var history: [LessonSession] {
        pass.sessions.filter { $0.status != .scheduled }.sorted { $0.date > $1.date }
    }

    private var recordedToday: Bool {
        history.contains { $0.status.consumesCredit && Calendar.current.isDateInToday($0.date) }
    }

    private var attendTitle: String {
        if recordedToday { return "오늘 수업 기록됨" }
        if let first = pending.first(where: { Calendar.current.isDateInToday($0.date) }) {
            let time = first.date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).hour().minute())
            return "오늘 " + time + " 수업 완료"
        }
        return "오늘 수업 완료"
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(pass.remaining)회 남음")
                        .font(.title.weight(.bold)).monospacedDigit()
                    Text("총 \(pass.total)회 중 \(pass.used)회 사용")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .ignore).accessibilityLabel("남은 레슨")
                .accessibilityValue("총 \(pass.total)회 중 \(pass.used)회 사용, \(pass.remaining)회 남음")
                .accessibilityIdentifier("lessonBalance")
                Button {
                    write { try JournalStore.attendLessonToday(in: pass.id) }
                } label: {
                    Label(attendTitle, systemImage: "checkmark.circle")
                }
                .disabled(pass.remaining == 0 || recordedToday)
                .accessibilityIdentifier("lessonAttendNow")
                Button(action: onRenew) { Label("이용권 연장", systemImage: "ticket") }
                    .accessibilityIdentifier("lessonRenew")
            }
            Section("수업 일정") {
                ForEach(pending) { session in
                    HStack {
                        Text(sessionDate(session.date))
                        Spacer()
                        Menu {
                            Button("수업 완료") { update(session, status: .attended) }
                                .disabled(!canCharge(session))
                            Button("일정 변경") { onSchedule(session) }
                            Button("수업 취소 · 차감 없음") { update(session, status: .cancelled) }
                            Button("결석 · 1회 차감", role: .destructive) { confirmCharge = session }
                                .disabled(!canCharge(session))
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(sessionDate(session.date) + " 수업 관리")
                        .accessibilityIdentifier("lessonSessionMenu-" + session.id.uuidString)
                    }
                }
                Button { onSchedule(nil) } label: { Label("수업 일정 추가", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier("lessonSchedule")
                Toggle("운동 달력에 표시", isOn: Binding(
                    get: { pass.isWorkoutPass },
                    set: { enabled in
                        write { try JournalStore.setLessonWorkoutCalendar(enabled, for: pass.id) }
                    }
                ))
                .accessibilityIdentifier("lessonWorkoutCalendar")
            }
            if !history.isEmpty {
                Section("수업 기록") {
                    ForEach(history) { session in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.status.lessonTitle)
                                Text(sessionDate(session.date)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(session.status.consumesCredit ? "차감 취소" : "일정 복원") {
                                write { try JournalStore.undoLessonSession(session, in: pass.id) }
                            }
                            .buttonStyle(.borderless).frame(minHeight: 44)
                            .accessibilityIdentifier("lessonUndo-" + session.id.uuidString)
                        }
                    }
                }
            }
            Section("등록·연장 내역") {
                let paid = pass.purchases.reduce(Decimal.zero) { $0 + Decimal($1.amount ?? 0) }
                if paid > 0 {
                    LabeledContent("기록한 결제 합계", value: won(paid))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("기록한 결제 합계").accessibilityValue(won(paid))
                        .accessibilityIdentifier("lessonPaidTotal")
                }
                ForEach(pass.purchases.sorted { $0.date > $1.date }) { purchase in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(purchase.count)회 추가").font(.body.weight(.medium))
                        let date = lessonDate(purchase.date)
                        Text(purchase.amount.map { date + " · " + won(Decimal($0)) } ?? date)
                            .font(.subheadline).foregroundStyle(.secondary)
                        if purchase.id == pass.purchases.first?.id, pass.initialUsed > 0 {
                            Text("등록 전 사용 \(pass.initialUsed)회").font(.caption).foregroundStyle(.secondary)
                        }
                        if let expenseID = purchase.expenseID, let expense = entries.first(where: { $0.id == expenseID }) {
                            Label(expense.displayTitle, systemImage: "creditcard")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("연결된 지출, " + expense.displayTitle)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .accessibilityIdentifier("lessonDetailList")
        .navigationTitle(pass.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("이번 결석으로 1회를 차감할까요?", isPresented: Binding(
            get: { confirmCharge != nil }, set: { if !$0 { confirmCharge = nil } }
        ), presenting: confirmCharge) { session in
            Button("취소", role: .cancel) {}
            Button("1회 차감", role: .destructive) { update(session, status: .chargedAbsence) }
        } message: { Text(pass.chargeNotice(for: $0)) }
        .alert("수업을 변경하지 못했어요", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }

    private func canCharge(_ session: LessonSession) -> Bool {
        pass.remaining > 0 && Calendar.current.compare(session.date, to: Date(), toGranularity: .day) != .orderedDescending
    }

    private func update(_ session: LessonSession, status: LessonStatus) {
        var updated = session
        updated.status = status
        write { try JournalStore.saveLessonSession(updated, in: pass.id, replacing: session) }
    }

    private func write(_ operation: () throws -> Void) {
        do { try operation() }
        catch { errorMessage = error.localizedDescription }
        onChange()
    }
}

private struct LessonScheduleForm: View {
    let pass: LessonPass
    let original: LessonSession?
    let onSaved: () -> Void
    let onDirtyChange: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session: LessonSession
    @State private var initialDate: Date
    @State private var confirmDiscard = false
    @State private var errorMessage: String?

    init(pass: LessonPass, original: LessonSession?, onSaved: @escaping () -> Void,
         onDirtyChange: @escaping (Bool) -> Void) {
        self.pass = pass
        self.original = original
        self.onSaved = onSaved
        self.onDirtyChange = onDirtyChange
        let session = original ?? LessonSession(date: Calendar.current.dateInterval(of: .minute, for: Date())?.start ?? Date())
        _session = State(initialValue: session)
        _initialDate = State(initialValue: session.date)
    }

    private var dirty: Bool { session.date != initialDate }

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("이용권", value: pass.title)
                DatePicker("수업 일시", selection: $session.date)
                    .accessibilityIdentifier("lessonSessionDate")
            }
            .navigationTitle(original == nil ? "수업 일정 추가" : "수업 일정 변경")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { if dirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        do {
                            try JournalStore.saveLessonSession(session, in: pass.id, replacing: original)
                            onSaved()
                        } catch { errorMessage = error.localizedDescription }
                    }
                    .disabled(original != nil && !dirty)
                    .accessibilityIdentifier("lessonSaveSchedule")
                }
            }
            .alert("변경을 버릴까요?", isPresented: $confirmDiscard) {
                Button("계속 작성", role: .cancel) {}
                Button("변경 사항 버리기", role: .destructive) { dismiss() }
            }
            .alert("일정을 저장하지 못했어요", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("확인") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
        .interactiveDismissDisabled(dirty)
        .onChange(of: dirty) { _, dirty in onDirtyChange(dirty) }
    }
}
