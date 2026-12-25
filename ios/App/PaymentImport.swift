import AppIntents
import SwiftUI
import UIKit

extension Notification.Name {
    static let dayfoldPaymentImported = Notification.Name("dayfold.payment.imported")
}

private enum PaymentImportError: LocalizedError {
    case locked

    var errorDescription: String? {
        "아이폰의 잠금을 해제한 뒤 결제 문자를 다시 가져와 주세요."
    }
}

struct PaymentShortcutRun: Codable {
    static let key = "lastPaymentShortcutResult"

    enum Outcome: Codable, Equatable {
        case saved, duplicate, locked, saveFailed
        case rejected(CardMessageParser.ParseError)

        var message: String {
            switch self {
            case .saved: return "지출을 기록했어요."
            case .duplicate: return "이미 기록한 결제예요."
            case .locked: return "지출에 접근하려면 아이폰 잠금을 해제해야 해요."
            case .saveFailed: return "결제를 읽었지만 저장하지 못했어요. 지출 목록을 확인한 뒤 다시 시도해 주세요."
            case .rejected(let reason): return reason.localizedDescription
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

    static func save(_ parsed: ParsedCardPayment, item: String?) async throws -> Receipt {
        guard await MainActor.run(body: { UIApplication.shared.isProtectedDataAvailable }) else {
            throw PaymentImportError.locked
        }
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
                suggestion = "가까운 약속 ‘" + event.title + "’에 연결할까요? 전체 결제 내역에서 선택하세요."
            } else if !candidates.isEmpty {
                suggestion = "가까운 약속이 여러 개예요. 전체 결제 내역에서 연결할 약속을 선택하세요."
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
            if let reason = error as? CardMessageParser.ParseError {
                PaymentShortcutRun.record(.rejected(reason))
            } else if error is PaymentImportError {
                PaymentShortcutRun.record(.locked)
            } else {
                PaymentShortcutRun.record(.saveFailed)
            }
            throw error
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
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PaymentShortcutRun.key) private var lastShortcutRun = Data()
    @State private var message = ""
    @State private var item = ""
    @State private var parsed: ParsedCardPayment?
    @State private var receipt: PaymentImportService.Receipt?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var writing: Bool

    var body: some View {
        Form {
            if let receipt {
                Section {
                    let status = receipt.alreadyRecorded ? "이미 기록한 결제예요" : "지출을 기록했어요"
                    Label(status, systemImage: "checkmark.circle")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(status)
                        .accessibilityIdentifier("paymentImportResult")
                    LabeledContent("사용처", value: receipt.entry.subject)
                    if let amount = receipt.entry.amount {
                        LabeledContent("결제액", value: "\(amount.formatted(.number.locale(Locale(identifier: "ko_KR"))))원")
                    }
                    if let event = receipt.entry.eventTitle {
                        LabeledContent("연결된 일정", value: event)
                    } else if let suggestion = receipt.suggestion {
                        Text(suggestion).font(.subheadline)
                            .accessibilityIdentifier("paymentImportSuggestion")
                    }
                    Button("완료") { dismiss() }
                }
            } else if let parsed {
                Section("결제 내용") {
                    LabeledContent("사용처", value: parsed.merchant)
                    LabeledContent("결제액", value: "\(parsed.amount.formatted(.number.locale(Locale(identifier: "ko_KR"))))원")
                    LabeledContent("결제 시각") {
                        Text(parsed.paidAt, format: .dateTime.year().month().day().hour().minute())
                    }
                    TextField("품목 또는 메모 (선택)", text: $item)
                        .focused($writing)
                        .accessibilityIdentifier("paymentImportItem")
                }
                Section {
                    Button(isSaving ? "저장 중…" : "지출에 저장") { save(parsed) }
                        .accessibilityIdentifier("paymentImportSave")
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
                } footer: {
                    Text("결제 시각과 원화 승인 금액, 사용처가 담긴 문자를 붙여넣으세요. 문자 원문은 저장하지 않아요.")
                }
                Section {
                    if let run = try? JSONDecoder().decode(PaymentShortcutRun.self, from: lastShortcutRun) {
                        LabeledContent("마지막 실행") {
                            Text(run.finishedAt, format: .dateTime.month().day().hour().minute().second())
                        }
                        Text(run.outcome.message)
                            .accessibilityIdentifier("paymentShortcutOutcome")
                    } else {
                        Text("아직 이 버전에 기록된 단축어 실행이 없어요.")
                            .accessibilityIdentifier("paymentShortcutOutcome")
                    }
                    DisclosureGroup("단축어에서 자동으로 가져오기") {
                        Text("1. 아이폰 단축어 → 자동화 → 새 자동화에서 ‘메시지’를 선택하세요.")
                        Text("2. 카드 문자를 보내는 발신자를 선택하고, 자동으로 처리하려면 ‘즉시 실행’을 고르세요.")
                        Text("3. Dayfold의 ‘카드 문자로 지출 기록’을 추가하세요. ‘결제 문자’에 메시지 변수를 넣고, 변수를 눌러 ‘받기 → 콘텐츠’를 고르세요.")
                        Text("품목은 비워 둬도 돼요. 결제 때마다 직접 입력하려면 품목 변수로 ‘매번 묻기’를 선택하세요.")
                        Text("잠금 중에는 잠금 해제가 필요할 수 있어요. 카드사 앱 푸시와 카카오톡 알림은 자동화 입력으로 받을 수 없어요.")
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("paymentShortcutGuide")
                } header: {
                    Text("단축어 실행 확인")
                } footer: {
                    Text("단축어에서 직접 실행한 경우도 표시돼요. 새 문자가 왔는데 시각이 바뀌지 않으면 단축어의 발신자 조건, 즉시 실행, 아이폰 잠금 상태를 확인하세요. 앱에서 붙여넣어도 이 시각은 바뀌지 않아요.")
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red).accessibilityIdentifier("paymentImportError") }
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
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save(_ payment: ParsedCardPayment) {
        guard !isSaving else { return }
        writing = false
        isSaving = true
        errorMessage = nil
        Task { @MainActor in
            defer { isSaving = false }
            do {
                receipt = try await PaymentImportService.save(payment, item: item)
                parsed = nil
                item = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
