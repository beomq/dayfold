import Foundation

enum LessonStatus: String, Codable, Equatable {
    case scheduled, attended, chargedAbsence, cancelled

    var consumesCredit: Bool { self == .attended || self == .chargedAbsence }
}

struct LessonSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var status: LessonStatus = .scheduled
    fileprivate var unbooked: Bool?
    fileprivate var revision: Int?

    var isQuickAttendance: Bool { unbooked == true }
    fileprivate var generation: Int { revision ?? 0 }

    init(id: UUID = UUID(), date: Date, status: LessonStatus = .scheduled) {
        self.id = id
        self.date = date
        self.status = status
    }
}

struct LessonPurchase: Identifiable, Codable, Equatable {
    let id: UUID
    let date: Date
    let count: Int
    var amount: Int?
    var expenseID: UUID?
}

enum LessonPayment: Equatable {
    case none
    case newExpense(Int)
    case existingExpense(UUID)

    fileprivate func matches(_ purchase: LessonPurchase) -> Bool {
        switch self {
        case .none: return purchase.amount == nil && purchase.expenseID == nil
        case let .newExpense(amount): return purchase.amount == amount && purchase.expenseID == purchase.id
        case let .existingExpense(id): return purchase.expenseID == id
        }
    }
}

struct LessonPass: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    var purchases: [LessonPurchase] = []
    var sessions: [LessonSession] = []
    let initialUsed: Int
    var workoutCalendar: Bool?

    var isWorkoutPass: Bool { workoutCalendar == true }
    var total: Int { purchases.reduce(0) { $0 + $1.count } }
    private var chargedSessions: Int { sessions.lazy.filter(\.status.consumesCredit).count }
    var used: Int { initialUsed + chargedSessions }
    var remaining: Int { total - used }

    static func areValid(_ passes: [Self], entries: [JournalEntry]) -> Bool {
        guard !passes.isEmpty else { return true }
        let expenses = Dictionary(entries.filter { $0.kind == .expense }.map { ($0.id, $0.amount) },
                                  uniquingKeysWith: { first, _ in first })
        var passIDs = Set<UUID>()
        var purchases = Set<UUID>()
        var sessions = Set<UUID>()
        var linkedExpenses = Set<UUID>()

        for pass in passes {
            guard passIDs.insert(pass.id).inserted, !pass.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let first = pass.purchases.first, pass.initialUsed >= 0, pass.initialUsed <= first.count
            else { return false }
            var count = 0
            for purchase in pass.purchases {
                guard purchase.count > 0, purchase.count <= Int.max - count,
                      purchase.date.timeIntervalSinceReferenceDate.isFinite,
                      purchases.insert(purchase.id).inserted, purchase.amount.map({ $0 > 0 }) ?? true else { return false }
                if let expenseID = purchase.expenseID {
                    guard let saved = expenses[expenseID], let amount = purchase.amount, saved == amount,
                          linkedExpenses.insert(expenseID).inserted else { return false }
                }
                count += purchase.count
            }
            let validSessions = pass.sessions.allSatisfy {
                $0.date.timeIntervalSinceReferenceDate.isFinite && $0.generation >= 0 &&
                    (!$0.isQuickAttendance || $0.status.consumesCredit) && sessions.insert($0.id).inserted
            }
            guard validSessions, pass.chargedSessions <= count - pass.initialUsed else { return false }
        }
        return true
    }

    fileprivate mutating func save(_ session: LessonSession, replacing original: LessonSession?, now: Date) throws {
        guard session.date.timeIntervalSinceReferenceDate.isFinite,
              original.map({ $0.id == session.id && $0.generation < Int.max }) ?? true else { throw LessonError.changed }
        let row = sessions.firstIndex { $0.id == session.id }
        var next = session
        next.unbooked = original?.unbooked ?? (original == nil && next.status.consumesCredit ? true : nil)
        next.revision = original.map { $0.generation + 1 }
        if let row, sessions[row] == next { return } // Retry of this exact transition.
        guard row.map({ sessions[$0] }) == original else { throw LessonError.changed }
        if let original, session == original { return }
        if next.isQuickAttendance && !next.status.consumesCredit { throw LessonError.changed }

        if next.status.consumesCredit {
            guard Calendar.autoupdatingCurrent.compare(next.date, to: now, toGranularity: .day) != .orderedDescending
            else { throw LessonError.futureAttendance }
            guard original?.status.consumesCredit == true || remaining > 0 else { throw LessonError.noCredits }
        }
        // DatePicker displays minutes and may carry invisible seconds from its initial value.
        if next.status != .cancelled && sessions.contains(where: {
            $0.id != next.id && $0.status != .cancelled &&
                Calendar.autoupdatingCurrent.isDate($0.date, equalTo: next.date, toGranularity: .minute)
        }) { throw LessonError.overlappingSession }
        if let row { sessions[row] = next } else { sessions.append(next) }
    }

    fileprivate mutating func undo(_ original: LessonSession) throws {
        guard original.status != .scheduled else { throw LessonError.changed }
        if original.isQuickAttendance {
            guard let row = sessions.firstIndex(where: { $0.id == original.id }) else { return }
            guard sessions[row] == original else { throw LessonError.changed }
            sessions.remove(at: row)
        } else {
            var restored = original
            restored.status = .scheduled
            try save(restored, replacing: original, now: Date())
        }
    }
}

private enum LessonError: LocalizedError {
    case invalidPurchase, changed, expenseUnavailable, expenseInUse, noCredits, futureAttendance, overlappingSession

    var errorDescription: String? {
        switch self {
        case .invalidPurchase: "이용권 이름과 회차, 결제 금액을 확인해 주세요."
        case .changed: "레슨 기록이 바뀌었어요. 다시 열어 확인해 주세요."
        case .expenseUnavailable: "선택한 지출을 찾을 수 없어요. 가계부에서 다시 골라 주세요."
        case .expenseInUse: "이미 이용권 결제에 연결된 지출이에요."
        case .noCredits: "남은 회차가 없어요. 이용권을 연장한 뒤 기록해 주세요."
        case .futureAttendance: "수업 완료와 결석 차감은 수업 날짜부터 기록할 수 있어요."
        case .overlappingSession: "같은 시각의 수업이 이미 있어요. 기존 수업을 확인해 주세요."
        }
    }
}

extension JournalStore {
    static func purchaseLessons(passID: UUID, title: String, creating: Bool, purchaseID: UUID, date: Date,
                                count: Int, payment: LessonPayment, initialUsed: Int = 0,
                                showOnWorkoutCalendar: Bool = false, at url: URL? = nil) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, count > 0, (0...count).contains(initialUsed), creating || initialUsed == 0,
              date.timeIntervalSinceReferenceDate.isFinite else {
            throw LessonError.invalidPurchase
        }
        try updateLessons(at: url) { passes, entries in
            let index = passes.firstIndex { $0.id == passID }
            if let index, let previous = passes[index].purchases.first(where: { $0.id == purchaseID }) {
                guard previous.count == count, previous.date == date, payment.matches(previous),
                      passes[index].title == name, creating == (passes[index].purchases.first?.id == purchaseID),
                      !creating || initialUsed == passes[index].initialUsed
                else { throw LessonError.changed }
                return
            }
            guard creating == (index == nil), !passes.contains(where: { $0.purchases.contains { $0.id == purchaseID } })
            else { throw LessonError.changed }

            var pass = index.map { passes[$0] } ?? LessonPass(id: passID, title: name, initialUsed: initialUsed,
                                                               workoutCalendar: showOnWorkoutCalendar ? true : nil)
            guard pass.title == name, count <= Int.max - pass.total else { throw LessonError.invalidPurchase }
            var purchase = LessonPurchase(id: purchaseID, date: date, count: count)
            switch payment {
            case .none: break
            case let .existingExpense(id):
                guard let entry = entries.first(where: { $0.id == id && $0.kind == .expense }), let amount = entry.amount
                else { throw LessonError.expenseUnavailable }
                guard !passes.contains(where: { $0.purchases.contains { $0.expenseID == id } })
                else { throw LessonError.expenseInUse }
                purchase.expenseID = id
                purchase.amount = amount
            case let .newExpense(amount):
                guard amount > 0 else { throw LessonError.invalidPurchase }
                guard !entries.contains(where: { $0.id == purchaseID }) else { throw LessonError.changed }
                let expense = JournalEntry(id: purchaseID, day: date, kind: .expense, subject: name,
                                           detail: "레슨", amount: amount, payment: PaymentRecord(paidAt: date))
                guard expense.isValid else { throw LessonError.invalidPurchase }
                entries.append(expense)
                purchase.expenseID = expense.id
                purchase.amount = amount
            }
            pass.purchases.append(purchase)
            if let index { passes[index] = pass } else { passes.append(pass) }
        }
    }

    static func setLessonWorkoutCalendar(_ enabled: Bool, for passID: UUID, at url: URL? = nil) throws {
        try updateLessons(at: url) { passes, _ in
            guard let index = passes.firstIndex(where: { $0.id == passID }) else { throw LessonError.changed }
            passes[index].workoutCalendar = enabled ? true : nil
        }
    }

    static func saveLessonSession(_ session: LessonSession, in passID: UUID, replacing original: LessonSession?,
                                  at url: URL? = nil) throws {
        try updateLessons(at: url) { passes, _ in
            guard let index = passes.firstIndex(where: { $0.id == passID }) else { throw LessonError.changed }
            if original == nil, passes.contains(where: { $0.id != passID && $0.sessions.contains { $0.id == session.id } }) {
                throw LessonError.changed
            }
            try passes[index].save(session, replacing: original, now: Date())
        }
    }

    static func attendLessonToday(in passID: UUID, now: Date = Date(), at url: URL? = nil) throws {
        try updateLessons(at: url) { passes, _ in
            guard let index = passes.firstIndex(where: { $0.id == passID }) else { throw LessonError.changed }
            let today = passes[index].sessions.filter { Calendar.autoupdatingCurrent.isDate($0.date, inSameDayAs: now) }
            guard !today.contains(where: \.status.consumesCredit) else { return }
            let booking = today.filter { $0.status == .scheduled }.min { $0.date < $1.date }
            var session = booking ?? LessonSession(date: now)
            session.status = .attended
            try passes[index].save(session, replacing: booking, now: now)
        }
    }

    static func undoLessonSession(_ original: LessonSession, in passID: UUID, at url: URL? = nil) throws {
        try updateLessons(at: url) { passes, _ in
            guard let index = passes.firstIndex(where: { $0.id == passID }) else { throw LessonError.changed }
            try passes[index].undo(original)
        }
    }
}
