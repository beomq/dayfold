import SwiftUI

enum JournalInputField {
    case subject, note, detail, amount, page, share, received
}

enum ExpenseSplitMode: String, CaseIterable {
    case personal = "내 결제"
    case half = "절반 정산"
    case advance = "전액 대리 결제"
    case custom = "내 몫 직접 입력"
}

func journalWholeNumber(_ text: String) -> Int? {
    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
    guard let first = parts.first, !first.isEmpty,
          parts.count == 1 || (first.count <= 3 && parts.dropFirst().allSatisfy { $0.count == 3 }),
          parts.joined().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
    return Int(parts.joined())
}

struct ExpenseSettlementInput: Equatable {
    var mode: ExpenseSplitMode = .personal
    var share = ""
    var received = ""

    init(entry: JournalEntry? = nil) {
        guard let entry, let payment = entry.payment else { return }
        if let personal = payment.personalShare {
            if personal == 0 { mode = .advance }
            else if payment.isHalfSplit == true { mode = .half }
            else { mode = .custom }
            share = String(personal)
        }
        if payment.reimbursed > 0 { received = String(payment.reimbursed) }
    }

    // The payer covers the extra won if the bill cannot be split evenly.
    private static func half(of total: Int) -> Int { total / 2 + total % 2 }

    func personalAmount(total: Int) -> Int? {
        switch mode {
        case .personal: return total
        case .half: return Self.half(of: total)
        case .advance: return 0
        case .custom:
            guard let value = journalWholeNumber(share), value <= total else { return nil }
            return value
        }
    }

    var receivedAmount: Int? { received.isEmpty ? 0 : journalWholeNumber(received) }

    func applying(to original: PaymentRecord, total: Int) -> PaymentRecord? {
        guard let personal = personalAmount(total: total), let paidBack = receivedAmount,
              paidBack <= total - personal else { return nil }
        var record = original
        record.personalShare = mode == .personal ? nil : personal
        record.reimbursed = paidBack
        record.isHalfSplit = mode == .half ? true : nil
        return record
    }
}

private func currency(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: "ko_KR"))) + "원"
}

struct ExpenseSettlementFields: View {
    @Binding var split: ExpenseSettlementInput
    let total: Int?
    var focus: FocusState<JournalInputField?>.Binding

    var body: some View {
        Section {
            Picker("정산", selection: $split.mode) {
                ForEach(ExpenseSplitMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(.secondary)
            .accessibilityIdentifier("expenseSplitMode")

            if split.mode == .custom {
                moneyInput("내 몫", text: $split.share, field: .share, id: "expensePersonalShare")
            }
            if let total, let personal = split.personalAmount(total: total) {
                let receivable = total - personal
                if split.mode != .personal && split.mode != .custom {
                    LabeledContent("내 몫", value: currency(personal))
                        .monospacedDigit()
                    if split.mode == .half && !total.isMultiple(of: 2) {
                        Text("나누고 남은 1원은 내 몫에 포함돼요.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if receivable > 0 || !split.received.isEmpty {
                    moneyInput("이미 받은 금액", text: $split.received, field: .received, id: "expenseReimbursed")
                    if let received = split.receivedAmount, received <= receivable {
                        let remaining = receivable - received
                        LabeledContent("받을 돈", value: currency(remaining))
                            .monospacedDigit()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("받을 돈")
                            .accessibilityValue(currency(remaining))
                            .accessibilityIdentifier("expenseOutstanding")
                        if remaining > 0 {
                            Button("전액 정산 받음") {
                                split.received = String(receivable)
                                focus.wrappedValue = nil
                            }
                            .accessibilityIdentifier("expenseReceiveAll")
                        }
                    } else {
                        Text("이미 받은 금액은 0원에서 \(currency(receivable)) 사이로 입력해 주세요.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                }
            } else if split.mode == .custom, let total {
                Text("내 몫은 0원에서 \(currency(total)) 사이로 입력해 주세요.")
                    .font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private func moneyInput(_ label: String, text: Binding<String>, field: JournalInputField, id: String) -> some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("0", text: text)
                    .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    .monospacedDigit().frame(maxWidth: 130)
                    .focused(focus, equals: field)
                    .accessibilityLabel(label).accessibilityIdentifier(id)
                Text("원").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = field }
    }
}
