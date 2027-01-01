import AppIntents
import SwiftUI
import UIKit

extension Notification.Name {
    static let dayfoldPaymentImported = Notification.Name("dayfold.payment.imported")
}

private enum PaymentImportError: LocalizedError {
    case locked
    case shortcut(PaymentShortcutRun.Outcome)

    var errorDescription: String? {
        switch self {
        case .locked: return "아이폰의 잠금을 해제한 뒤 결제 문자를 다시 가져와 주세요."
        case .shortcut(let outcome): return [outcome.result, outcome.nextStep].compactMap { $0 }.joined(separator: " ")
        }
    }
}

// What happened and the one thing to do about it. The next step differs between a shortcut and a pasted message.
extension CardMessageParser.ParseError {
    var result: String {
        switch self {
        case .missingBody: return "결제 문자 내용이 비어 있어요."
        case .senderNumberOnly: return "문자 내용 없이 전화번호만 있어요."
        case .notDomesticApproval: return "국내 원화 승인 문자로 확인하지 못해 저장하지 않았어요."
        case .unclearAmount: return "결제 금액을 하나로 정하지 못해 저장하지 않았어요."
        case .unclearTime: return "결제 날짜와 시각을 확인하지 못해 저장하지 않았어요."
        case .unclearMerchant: return "사용처를 구분하지 못해 저장하지 않았어요."
        }
    }

    func nextStep(inShortcut: Bool) -> String {
        switch self {
        case .missingBody, .senderNumberOnly:
            return inShortcut ? "단축어의 결제 문자에 ‘메시지 → 콘텐츠’를 연결해 주세요." : "승인 문자 내용을 붙여넣어 주세요."
        case .unclearTime where !inShortcut:
            return "문자 안의 날짜에 연도를 넣어 ‘2026/01/06 14:18’처럼 고쳐 주세요. 그래도 안 되면 직접 입력해 주세요."
        case .notDomesticApproval, .unclearAmount, .unclearTime, .unclearMerchant:
            return "필요한 지출은 직접 입력해 주세요."
        }
    }
}

struct PaymentShortcutRun: Codable {
    static let key = "lastPaymentShortcutResult"

    enum Outcome: Codable, Equatable {
        case saved, duplicate, locked, saveFailed
        case rejected(CardMessageParser.ParseError)

        var result: String {
            switch self {
            case .saved: return "지출을 기록했어요."
            case .duplicate: return "이미 기록한 결제예요."
            case .locked: return "아이폰이 잠겨 있어 기록하지 못했어요."
            case .saveFailed: return "결제를 읽었지만 저장하지 못했어요."
            case .rejected(let reason): return reason.result
            }
        }

        var nextStep: String? {
            switch self {
            case .saved, .duplicate: return nil
            case .locked: return "잠금을 해제하고 단축어를 다시 실행해 주세요."
            case .saveFailed: return "전체 결제 내역을 확인해 주세요."
            case .rejected(let reason): return reason.nextStep(inShortcut: true)
            }
        }
    }

    let finishedAt: Date
    let outcome: Outcome

    static func record(_ outcome: Outcome) {
        // The single result contains no sender, body, amount, merchant, or journal ID.
        let run = Self(finishedAt: Date(), outcome: outcome)
        if let data = try? JSONEncoder().encode(run) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum PaymentImportService {
    struct Receipt {
        let entry: JournalEntry
        let alreadyRecorded: Bool
        let suggestion: String?

        var shortcutSummary: String {
            if alreadyRecorded { return "이미 기록한 결제예요." }
            if let event = entry.eventTitle { return "지출을 ‘" + event + "’에 연결했어요." }
            if let suggestion { return "지출을 기록했어요. " + suggestion }
            return "지출을 기록했어요."
        }
    }

    private static func requireUnlocked() async throws {
        guard await MainActor.run(body: { UIApplication.shared.isProtectedDataAvailable }) else {
            throw PaymentImportError.locked
        }
    }

    static func recorded(like parsed: ParsedCardPayment) async throws -> JournalEntry? {
        try await requireUnlocked()
        return try await Task.detached(priority: .userInitiated) {
            recorded(like: parsed, in: try JournalStore.load())
        }.value
    }

    /// An expense of the same minute and amount, first one with the same merchant. The message can have been written
    /// differently and the merchant edited since. It can also be another payment, so only the person can tell.
    /// The very same message is never saved twice anyway.
    static func recorded(like parsed: ParsedCardPayment, in entries: [JournalEntry]) -> JournalEntry? {
        guard !entries.contains(where: { $0.payment?.fingerprint == parsed.fingerprint }) else { return nil }
        let alike = entries.filter { entry in
            guard entry.kind == .expense, entry.amount == parsed.amount, let paidAt = entry.payment?.paidAt else { return false }
            return Calendar.autoupdatingCurrent.isDate(paidAt, equalTo: parsed.paidAt, toGranularity: .minute)
        }
        return alike.first { isSameMerchant($0, parsed) } ?? alike.first
    }

    private static func isSameMerchant(_ entry: JournalEntry, _ parsed: ParsedCardPayment) -> Bool {
        entry.subject.filter { !$0.isWhitespace } == parsed.merchant.filter { !$0.isWhitespace }
    }

    static func question(about entry: JournalEntry, for parsed: ParsedCardPayment) -> (title: String, message: String) {
        if isSameMerchant(entry, parsed) {
            return ("이미 기록한 결제가 있어요",
                    "‘" + entry.subject + "’의 같은 시각, 같은 금액 기록이에요. 실제로 두 번 결제했을 때만 따로 저장하세요.")
        }
        let merchant = entry.subject.isEmpty ? "기록한 지출에는 사용처가 없어요." : "‘" + entry.subject + "’에서 쓴 지출로 기록되어 있어요."
        return ("같은 시각, 같은 금액의 지출이 있어요", merchant + " 다른 결제일 때만 따로 저장하세요.")
    }

    static func save(_ parsed: ParsedCardPayment, item: String?) async throws -> Receipt {
        try await requireUnlocked()
        let receipt = try await Task.detached(priority: .userInitiated) {
            var entry = JournalEntry(day: parsed.paidAt, kind: .expense, subject: parsed.merchant,
                                     note: item?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                                     amount: parsed.amount)
            entry.payment = PaymentRecord(paidAt: parsed.paidAt, fingerprint: parsed.fingerprint)
            let events = matchingEvents(at: parsed.paidAt)
            if let events {
                entry = PaymentMatching.autoLink(entry, events: events)
            }
            let saved = try JournalStore.saveImportedPayment(entry)
            let candidates = events.map { PaymentMatching.candidates(for: saved, events: $0) } ?? []
            let suggestion: String?
            if candidates.count == 1, let event = candidates.first {
                suggestion = "전체 결제 내역에서 가까운 약속 ‘" + event.title + "’에 연결할 수 있어요."
            } else if !candidates.isEmpty {
                suggestion = "가까운 약속이 여러 개라 전체 결제 내역에서 골라 주세요."
            } else {
                suggestion = nil
            }
            return Receipt(entry: saved, alreadyRecorded: saved.id != entry.id, suggestion: suggestion)
        }.value
        await MainActor.run {
            NotificationCenter.default.post(name: .dayfoldPaymentImported, object: nil)
        }
        return receipt
    }

    private static func matchingEvents(at date: Date) -> [DayEvent]? {
        // Record the expense even if a calendar is unavailable. A partial list can
        // incorrectly make an overlapping appointment look like the only match.
        guard let local = try? DayStore.load(includingLinkedWorkouts: false) else { return nil }
        let window = PaymentMatching.calendarSearchWindow(around: date)
        let external = DeviceCalendars.snapshot(from: window.start, to: window.end)
        guard external.isComplete else { return nil }
        return local.filter { $0.start < window.end && $0.end > window.start } + external.events
    }
}

struct RecordCardPaymentIntent: AppIntent {
    static let title: LocalizedStringResource = "카드 문자로 지출 기록"
    static let description = IntentDescription("원화 결제 승인 문자에서 시각과 금액, 사용처를 읽어 Dayfold 지출에 기록합니다.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "결제 문자", description: "수신한 메시지 변수의 ‘콘텐츠’를 선택하세요.",
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var message: String

    @Parameter(title: "품목", description: "기억하고 싶은 내용을 선택해서 남기세요.", inputConnectionBehavior: .never)
    var item: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$message)로 지출 기록") {
            \.$item
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let parsed = try CardMessageParser.parse(message)
            let receipt = try await PaymentImportService.save(parsed, item: item)
            PaymentShortcutRun.record(receipt.alreadyRecorded ? .duplicate : .saved)
            return .result(dialog: "\(receipt.shortcutSummary)")
        } catch {
            let outcome: PaymentShortcutRun.Outcome
            if let reason = error as? CardMessageParser.ParseError {
                outcome = .rejected(reason)
            } else if error is PaymentImportError {
                outcome = .locked
            } else {
                outcome = .saveFailed
            }
            PaymentShortcutRun.record(outcome)
            throw PaymentImportError.shortcut(outcome)
        }
    }
}

struct DayfoldPaymentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordCardPaymentIntent(), phrases: ["\(.applicationName)에 카드 문자 기록"],
                    shortTitle: "카드 문자로 지출 기록", systemImageName: "creditcard")
    }
}

struct PaymentImportView: View {
    /// Shows a saved payment among all payments. Settings has no such list to go to.
    var onOpenPayment: ((UUID) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage(PaymentShortcutRun.key) private var lastShortcutRun = Data()
    @State private var message = ""
    @State private var item = ""
    @State private var parsed: ParsedCardPayment?
    @State private var receipt: PaymentImportService.Receipt?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var failures = 0
    @State private var recorded: JournalEntry?
    @State private var question = (title: "", message: "")
    @FocusState private var writing: Bool
    @AccessibilityFocusState private var readingError: Bool

    var body: some View {
        ScrollViewReader { proxy in
            form
                .task(id: failures) {
                    guard errorMessage != nil else { return }
                    withAnimation { proxy.scrollTo(Self.errorID, anchor: .center) }
                    // The same reason can come twice. Leave it first, so that it is read out again.
                    readingError = false
                    await Task.yield()
                    readingError = true
                }
                // Saving happens far down at large text sizes. Without this the result starts above the screen.
                .task(id: receipt?.entry.id) {
                    guard receipt != nil else { return }
                    withAnimation { proxy.scrollTo(Self.resultID, anchor: .top) }
                }
        }
        .alert(question.title, isPresented: Binding(
            get: { recorded != nil }, set: { if !$0 { recorded = nil } }
        ), presenting: recorded) { entry in
            if let onOpenPayment {
                Button("기록한 내역 열기") { onOpenPayment(entry.id) }
            }
            Button("그래도 따로 저장") {
                if let parsed { save(parsed, separately: true) }
            }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text(question.message)
        }
    }

    private static let errorID = "paymentImportError"
    private static let resultID = "paymentImportResult"
    /// With its year, or it would only be read for 45 days.
    static let example = "Day카드 승인 12,500원 2026/01/06 14:18 구름찻집"

    @ViewBuilder
    private var errorRow: some View {
        if let errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(.red)
                .id(Self.errorID)
                .accessibilityElement(children: .combine)
                .accessibilityFocused($readingError)
                .accessibilityIdentifier(Self.errorID)
        }
    }

    // The values are what has to be checked, so they are not paler than their names.
    private func detail(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(Color.primary) }
    }

    private func amountDetail(_ amount: Int) -> some View {
        LabeledContent("결제액") {
            Text("\(amount.formatted(.number.locale(Locale(identifier: "ko_KR"))))원")
                .fontWeight(.semibold).monospacedDigit().foregroundStyle(Color.primary)
        }
    }

    private var form: some View {
        Form {
            if let receipt {
                Section {
                    let status = receipt.alreadyRecorded ? "이미 기록한 결제예요" : "지출을 기록했어요"
                    Label(status, systemImage: "checkmark.circle")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(status)
                        .id(Self.resultID)
                        .accessibilityIdentifier(Self.resultID)
                    detail("사용처", receipt.entry.subject)
                    if let amount = receipt.entry.amount { amountDetail(amount) }
                    if let event = receipt.entry.eventTitle {
                        detail("연결된 일정", event)
                    } else if let suggestion = receipt.suggestion {
                        Text(suggestion).font(.subheadline)
                            .accessibilityIdentifier("paymentImportSuggestion")
                        if let onOpenPayment {
                            Button("이 결제 내역 열기") { onOpenPayment(receipt.entry.id) }
                                .accessibilityIdentifier("paymentImportOpenEntry")
                        }
                    }
                    Button("완료") { dismiss() }
                }
            } else if let parsed {
                Section {
                    detail("사용처", parsed.merchant)
                    amountDetail(parsed.amount)
                    LabeledContent("결제 시각") {
                        Text(parsed.paidAt, format: .dateTime.year().month().day().hour().minute())
                            .foregroundStyle(Color.primary)
                    }
                    TextField("품목 또는 메모 (선택)", text: $item)
                        .focused($writing)
                        .accessibilityIdentifier("paymentImportItem")
                } header: {
                    Text("결제 내용")
                } footer: {
                    Text("승인 문자 원문은 저장하지 않아요.")
                }
                Section {
                    Button(isSaving ? "저장 중…" : "지출에 저장") { save(parsed) }
                        .accessibilityIdentifier("paymentImportSave")
                    errorRow
                    Button("다른 문자 입력") {
                        self.parsed = nil
                        item = ""
                        errorMessage = nil
                    }
                }.disabled(isSaving)
            } else {
                Section {
                    TextField("결제 승인 문자", text: $message, axis: .vertical)
                        .lineLimit(3...6)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($writing)
                        // The last result is about the text before this edit.
                        .onChange(of: message) { errorMessage = nil }
                        .accessibilityIdentifier("paymentMessageText")
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first {
                            message = text
                            errorMessage = nil
                            writing = false
                        }
                    }
                    .accessibilityLabel("승인 문자 붙여넣기")
                    .accessibilityIdentifier("paymentImportPaste")
                    Button("결제 내용 확인") { review() }
                        .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("paymentImportReview")
                    errorRow
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("예: " + Self.example)
                            .accessibilityIdentifier("paymentImportExample")
                        Text("결제 시각과 원화 승인 금액, 사용처가 담긴 문자를 붙여넣으세요. 45일이 지난 문자는 예시처럼 날짜에 연도를 넣어 주세요. 문자 원문은 저장하지 않아요.")
                    }
                }
                Section {
                    if let run = try? JSONDecoder().decode(PaymentShortcutRun.self, from: lastShortcutRun) {
                        LabeledContent("마지막 실행") {
                            Text(run.finishedAt, format: .dateTime.month().day().hour().minute().second())
                        }
                        Text(run.outcome.result)
                            .accessibilityIdentifier("paymentShortcutOutcome")
                        if let nextStep = run.outcome.nextStep {
                            Text(nextStep).font(.subheadline)
                                .accessibilityIdentifier("paymentShortcutNextStep")
                        }
                        DisclosureGroup("실행 시각이 바뀌지 않을 때") {
                            Text("새 문자가 왔는데 시각이 그대로면 단축어의 발신자 조건, 즉시 실행, 아이폰 잠금 상태를 확인하세요.")
                            Text("단축어에서 직접 실행해도 시각이 바뀌어요. 앱에서 붙여넣으면 바뀌지 않아요.")
                        }
                        .font(.subheadline)
                        .accessibilityIdentifier("paymentShortcutHelp")
                    } else {
                        Text("아직 단축어 실행 기록이 없어요. 아래에서 설정 방법을 확인해 보세요.")
                            .accessibilityIdentifier("paymentShortcutOutcome")
                    }
                    Text("국내 원화 승인 문자만 기록해요. 취소·환불·해외 결제와 카드사 앱 알림, 카카오톡은 자동으로 기록하지 않아요.")
                        .font(.subheadline)
                        .accessibilityIdentifier("paymentShortcutLimits")
                    DisclosureGroup("단축어에서 자동으로 가져오기") {
                        Text("아이폰이 잠겨 있으면 잠금 해제가 필요할 수 있어요. 처리 결과는 이 화면과 전체 결제 내역에서 확인하세요.")
                        Text("1. 아이폰 단축어 → 자동화 → 새 자동화에서 ‘메시지’를 선택하세요.")
                        Text("2. 카드 문자를 보내는 발신자를 선택하고, 자동으로 처리하려면 ‘즉시 실행’을 고르세요.")
                        Text("3. Dayfold의 ‘카드 문자로 지출 기록’을 추가하세요. ‘결제 문자’에 메시지 변수를 넣고, 변수를 눌러 ‘받기 → 콘텐츠’를 고르세요.")
                        Text("품목은 비워 둬도 돼요. 결제 때마다 직접 입력하려면 품목 변수로 ‘매번 묻기’를 선택하세요.")
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("paymentShortcutGuide")
                } header: {
                    Text("단축어 실행 확인")
                }
            }
        }
        .privacySensitive()
        .navigationTitle("결제 문자 가져오기")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isSaving)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if writing {
                Button("키보드 닫기") { writing = false }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.bar)
                    .accessibilityIdentifier("paymentImportDismissKeyboard")
            }
        }
        .toolbar {
            if receipt == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("닫기") { dismiss() }.disabled(isSaving)
                }
            }
        }
    }

    private func review() {
        writing = false
        do {
            parsed = try CardMessageParser.parse(message)
            message = ""
            errorMessage = nil
        } catch let reason as CardMessageParser.ParseError {
            fail(reason.result + " " + reason.nextStep(inShortcut: false))
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ reason: String) {
        errorMessage = reason
        failures += 1
    }

    private func save(_ payment: ParsedCardPayment, separately: Bool = false) {
        guard !isSaving else { return }
        writing = false
        isSaving = true
        errorMessage = nil
        Task { @MainActor in
            defer { isSaving = false }
            do {
                if !separately, let earlier = try await PaymentImportService.recorded(like: payment) {
                    question = PaymentImportService.question(about: earlier, for: payment)
                    recorded = earlier
                    return
                }
                receipt = try await PaymentImportService.save(payment, item: item)
                parsed = nil
                item = ""
            } catch {
                fail(error.localizedDescription)
            }
        }
    }
}
