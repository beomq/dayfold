import Foundation

enum JournalKind: String, CaseIterable, Codable, Identifiable {
    case interview, expense, reading, memo

    var id: Self { self }
    var title: String {
        switch self {
        case .interview: return "면접"
        case .expense: return "지출"
        case .reading: return "독서"
        case .memo: return "메모"
        }
    }
}

private func journalCalendar(in timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
}

struct JournalEntry: Identifiable, Equatable, Codable {
    var id: UUID
    let createdAt: Date
    private var civilDay: DateComponents
    var kind: JournalKind
    var subject: String
    var note: String
    var detail: String
    var amount: Int?
    var page: Int?
    var eventID: String?
    var eventTitle: String?
    var starred: Bool
    var payment: PaymentRecord?
    private(set) var readingDayMark: Bool?

    init(id: UUID = UUID(), day: Date, kind: JournalKind = .memo, subject: String = "", note: String = "",
         detail: String = "", amount: Int? = nil, page: Int? = nil, eventID: String? = nil,
         eventTitle: String? = nil, starred: Bool = false, createdAt: Date = Date(),
         timeZone: TimeZone = .autoupdatingCurrent, payment: PaymentRecord? = nil) {
        self.id = id
        self.createdAt = createdAt
        civilDay = journalCalendar(in: timeZone).dateComponents([.year, .month, .day], from: day)
        self.kind = kind
        self.subject = subject
        self.note = note
        self.detail = detail
        self.amount = amount
        self.page = page
        self.eventID = eventID
        self.eventTitle = eventTitle
        self.starred = starred
        self.payment = payment
    }

    static func readingMark(day: Date, now: Date, timeZone: TimeZone) -> Self {
        var entry = Self(day: day, kind: .reading, createdAt: now, timeZone: timeZone)
        entry.readingDayMark = true
        return entry
    }

    // A mark with added details belongs to the reader's journal. A calendar tap must never delete it.
    var isPlainReadingMark: Bool {
        readingDayMark == true && kind == .reading && subject.isEmpty && note.isEmpty && page == nil &&
            detail.isEmpty && eventID == nil && eventTitle == nil && !starred
    }

    var day: Date {
        get { day(in: .autoupdatingCurrent) }
        set { civilDay = journalCalendar(in: .autoupdatingCurrent).dateComponents([.year, .month, .day], from: newValue) }
    }

    func day(in timeZone: TimeZone) -> Date {
        journalCalendar(in: timeZone).date(from: civilDay) ?? .distantPast
    }

    var isValid: Bool {
        guard civilDay.year != nil, civilDay.month != nil, civilDay.day != nil,
              civilDay.isValidDate(in: journalCalendar(in: .gmt)) else { return false }
        if let payment {
            guard kind == .expense, let amount, payment.isValid(for: amount) else { return false }
        }
        let hasSubject = !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasNote = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch kind {
        case .interview: return hasSubject || hasNote
        case .expense: return amount.map { $0 > 0 } ?? false
        case .reading: return (hasSubject || readingDayMark == true) && (page.map { $0 > 0 } ?? true)
        case .memo: return hasNote
        }
    }

    private var chronologicalOrder: (Date, Date, String) {
        (day(in: .gmt), createdAt, id.uuidString)
    }

    static func history(in entries: [Self], before entry: Self) -> [Self] {
        let cutoff = entry.chronologicalOrder
        // Resolve the civil day and UUID once per candidate, not on every comparison.
        var matches: [(index: Int, order: (Date, Date, String))] = []
        for (index, candidate) in entries.enumerated() where candidate.id != entry.id && candidate.kind == entry.kind {
            guard !candidate.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let order = candidate.chronologicalOrder
            if order < cutoff { matches.append((index, order)) }
        }
        matches.sort { $0.order > $1.order }
        return matches.map { entries[$0.index] }
    }

    static func weeklyMoment(in entries: [Self], on day: Date, calendar: Calendar) -> Self? {
        guard calendar.component(.weekday, from: day) == 1,
              let sunday = calendar.dateInterval(of: .day, for: day),
              let monday = calendar.date(byAdding: .day, value: -6, to: sunday.start) else { return nil }
        let week = monday..<sunday.end
        return entries.filter { $0.starred && week.contains($0.day(in: calendar.timeZone)) }
            .max { $0.chronologicalOrder < $1.chronologicalOrder }
    }
}

enum JournalStore {
    private static let writerLock = NSLock()

    private struct FileContents: Codable, Equatable {
        var version = 1
        var entries: [JournalEntry] = []
        var state = RoutineState()
        var lessons: [LessonPass] = []

        init() {}

        private enum CodingKeys: String, CodingKey { case version, entries, state, lessons }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            version = try fields.decode(Int.self, forKey: .version)
            guard (1...6).contains(version) else { throw StoreError.unsupportedVersion }
            entries = try fields.decode([JournalEntry].self, forKey: .entries)
            if version >= 2 { state = try fields.decode(RoutineState.self, forKey: .state) }
            if version >= 5 { lessons = try fields.decode([LessonPass].self, forKey: .lessons) }
            if version == 2 && !state.checks.isEmpty {
                // V2 kept only the routine ID. Preserve its last known display before it can change again.
                let known = Dictionary(state.routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for index in state.checks.indices where state.checks[index].snapshot == nil {
                    state.checks[index].snapshot = known[state.checks[index].routineID]
                }
            }
        }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(version, forKey: .version)
            try fields.encode(entries, forKey: .entries)
            if version >= 2 { try fields.encode(state, forKey: .state) }
            if version >= 5 { try fields.encode(lessons, forKey: .lessons) }
        }

        mutating func updateLessonExpense(id: UUID, amount: Int?) {
            for index in lessons.indices {
                if let purchase = lessons[index].purchases.firstIndex(where: { $0.expenseID == id }) {
                    if let amount {
                        lessons[index].purchases[purchase].amount = amount
                    } else {
                        // Keep the amount in purchase history even if the journal row is removed.
                        lessons[index].purchases[purchase].expenseID = nil
                    }
                    return
                }
            }
        }
    }

    private enum StoreError: LocalizedError {
        case corrupt, unsupportedVersion, invalidEntry, conflict, unavailableRoutineDay
        var errorDescription: String? {
            switch self {
            case .corrupt: return "저장된 기록을 읽을 수 없습니다. 원본 파일은 보존했습니다."
            case .unsupportedVersion: return "더 새로운 버전에서 저장한 기록입니다. 앱을 업데이트해 주세요."
            case .invalidEntry: return "기록의 필수 내용을 확인해 주세요."
            case .conflict: return "이 기록이 변경되었습니다. 최신 기록을 다시 열어 주세요."
            case .unavailableRoutineDay: return "오늘까지 예정된 날짜에만 루틴을 완료할 수 있어요."
            }
        }
    }

    private static func fileURL() throws -> URL {
        #if DEBUG && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["DAYFOLD_UI_TEST_JOURNAL"],
           let id = UUID(uuidString: raw) {
            return FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-ui-\(id.uuidString).json")
        }
        #endif
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
        return directory.appendingPathComponent("dayfold-journal.json")
    }

    static func load() throws -> [JournalEntry] { try load(from: fileURL()) }

    static func snapshot() throws -> (entries: [JournalEntry], routines: RoutineState, lessons: [LessonPass]) {
        let file = try read(at: fileURL())
        return (file.entries, file.state, file.lessons)
    }

    static func lessonPasses(at url: URL) throws -> [LessonPass] { try read(at: url).lessons }

    static func updateLessons(at url: URL?, _ body: (inout [LessonPass], inout [JournalEntry]) throws -> Void) throws {
        _ = try change(at: url ?? fileURL()) { file in try body(&file.lessons, &file.entries) }
    }

    static func load(from url: URL) throws -> [JournalEntry] {
        try read(at: url).entries
    }

    private static func read(at url: URL) throws -> FileContents {
        do {
            let file = try JSONDecoder().decode(FileContents.self, from: Data(contentsOf: url))
            let fingerprints = file.entries.compactMap { $0.payment?.fingerprint }
            guard file.state.isValid, file.entries.allSatisfy(\.isValid),
                  LessonPass.areValid(file.lessons, entries: file.entries),
                  Set(file.entries.map(\.id)).count == file.entries.count,
                  Set(fingerprints).count == fingerprints.count else { throw StoreError.corrupt }
            return file
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return FileContents()
        } catch is DecodingError {
            throw StoreError.corrupt
        }
    }

    static func save(_ entry: JournalEntry, replacing original: JournalEntry?) throws -> [JournalEntry] {
        try save(entry, replacing: original, at: fileURL())
    }

    static func save(_ entry: JournalEntry, replacing original: JournalEntry?, at url: URL) throws -> [JournalEntry] {
        guard entry.isValid else { throw StoreError.invalidEntry }
        return try change(at: url) { file in
            if let original, original.id != entry.id { throw StoreError.conflict }
            if let fingerprint = entry.payment?.fingerprint,
               file.entries.contains(where: { $0.id != entry.id && $0.payment?.fingerprint == fingerprint }) {
                throw StoreError.conflict
            }
            if let index = file.entries.firstIndex(where: { $0.id == entry.id }) {
                if file.entries[index] == entry { return }
                guard file.entries[index] == original else { throw StoreError.conflict }
                file.entries[index] = entry
                file.updateLessonExpense(id: entry.id, amount: entry.kind == .expense ? entry.amount : nil)
            } else {
                guard original == nil else { throw StoreError.conflict }
                file.entries.append(entry)
            }
        }.entries
    }

    static func saveImportedPayment(_ entry: JournalEntry) throws -> JournalEntry {
        try saveImportedPayment(entry, at: fileURL())
    }

    // A repeated shortcut can arrive after the buyer edits the item, changes its appointment or splits the bill.
    // Return the current journal row without replacing those edits.
    static func saveImportedPayment(_ entry: JournalEntry, at url: URL) throws -> JournalEntry {
        guard entry.isValid, let fingerprint = entry.payment?.fingerprint else { throw StoreError.invalidEntry }
        var saved = entry
        _ = try change(at: url) { file in
            if let previous = file.entries.first(where: { $0.payment?.fingerprint == fingerprint }) {
                saved = previous
            } else {
                guard !file.entries.contains(where: { $0.id == entry.id }) else { throw StoreError.conflict }
                file.entries.append(entry)
            }
        }
        return saved
    }

    static func delete(_ entry: JournalEntry) throws -> [JournalEntry] {
        try delete(entry, at: fileURL())
    }

    static func delete(_ entry: JournalEntry, at url: URL) throws -> [JournalEntry] {
        try change(at: url) { file in
            guard let index = file.entries.firstIndex(where: { $0.id == entry.id }) else { return }
            guard file.entries[index] == entry else { throw StoreError.conflict }
            file.entries.remove(at: index)
            file.updateLessonExpense(id: entry.id, amount: nil)
        }.entries
    }

    private static func change(at url: URL, _ body: (inout FileContents) throws -> Void) throws -> FileContents {
        writerLock.lock()
        defer { writerLock.unlock() }
        let original = try read(at: url)
        var file = original
        try body(&file)
        if file != original {
            if file.version >= 6 || file.entries.contains(where: { $0.readingDayMark == true }) ||
                file.lessons.contains(where: \.isWorkoutPass) {
                file.version = 6
            } else if !file.lessons.isEmpty || file.state.requiresActivityFormat {
                file.version = 5
            } else if file.version < 4 {
                if file.entries.contains(where: { $0.payment != nil }) { file.version = 4 }
                else if !file.state.routines.isEmpty { file.version = file.state.checks.isEmpty ? 2 : 3 }
            }
            let data = try JSONEncoder().encode(file)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        }
        return file
    }
}

extension JournalStore {
    static func markReading(on day: Date, at url: URL? = nil, now: Date = Date(),
                            calendar: Calendar = .autoupdatingCurrent) throws {
        guard calendar.compare(day, to: now, toGranularity: .day) != .orderedDescending else {
            throw ReadingDayError.futureDay
        }
        _ = try change(at: url ?? fileURL()) { file in
            guard !file.entries.contains(where: {
                $0.kind == .reading && calendar.isDate($0.day(in: calendar.timeZone), inSameDayAs: day)
            }) else { return }
            let key = DayRoutine.dayKey(day, calendar: calendar)
            let alreadyRead = file.state.checks.contains { check in
                guard check.day == key, check.outcome == .completed else { return false }
                return check.snapshot?.isReading ?? file.state.routines.first { $0.id == check.routineID }?.isReading ?? false
            }
            if !alreadyRead {
                file.entries.append(.readingMark(day: day, now: now, timeZone: calendar.timeZone))
            }
        }
    }

    static func removeReadingMark(_ original: JournalEntry, at url: URL? = nil) throws {
        guard original.isPlainReadingMark else { throw StoreError.conflict }
        _ = try delete(original, at: url ?? fileURL())
    }

    static func routineState() throws -> RoutineState { try routineState(at: fileURL()) }

    static func routineState(at url: URL) throws -> RoutineState { try read(at: url).state }

    static func saveRoutine(_ routine: DayRoutine, replacing original: DayRoutine?) throws -> RoutineState {
        try saveRoutine(routine, replacing: original, at: fileURL())
    }

    static func saveRoutine(_ routine: DayRoutine, replacing original: DayRoutine?, at url: URL) throws -> RoutineState {
        guard routine.isValid else { throw StoreError.invalidEntry }
        return try change(at: url) { file in
            if let original, original.id != routine.id { throw StoreError.conflict }
            if let index = file.state.routines.firstIndex(where: { $0.id == routine.id }) {
                if file.state.routines[index] == routine { return }
                guard file.state.routines[index] == original, routine.archivedDay == nil,
                      original?.archivedDay == nil else { throw StoreError.conflict }
                file.state.routines[index] = routine
            } else {
                guard original == nil, routine.archivedDay == nil else { throw StoreError.conflict }
                file.state.routines.append(routine)
            }
        }.state
    }

    static func archiveRoutine(_ routine: DayRoutine, on date: Date) throws -> RoutineState {
        try archiveRoutine(routine, on: date, at: fileURL())
    }

    static func archiveRoutine(_ routine: DayRoutine, on date: Date, at url: URL,
                               calendar: Calendar = .autoupdatingCurrent) throws -> RoutineState {
        try change(at: url) { file in
            guard let index = file.state.routines.firstIndex(where: { $0.id == routine.id }) else { throw StoreError.conflict }
            var archived = routine
            archived.archivedDay = DayRoutine.dayKey(date, calendar: calendar)
            if file.state.routines[index] == archived { return }
            guard file.state.routines[index] == routine, routine.archivedDay == nil else { throw StoreError.conflict }
            file.state.routines[index] = archived
        }.state
    }

    static func completeRoutine(_ routine: DayRoutine, on date: Date, page: Int?, note: String) throws -> RoutineState {
        try completeRoutine(routine, on: date, page: page, note: note, at: fileURL())
    }

    static func completeRoutine(_ routine: DayRoutine, on date: Date, page: Int?, note: String, at url: URL,
                                now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) throws -> RoutineState {
        let key = DayRoutine.dayKey(date, calendar: calendar)
        let quote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return try change(at: url) { file in
            guard key <= DayRoutine.dayKey(now, calendar: calendar) else { throw StoreError.unavailableRoutineDay }
            if let existing = file.state.checks.first(where: { $0.routineID == routine.id && $0.day == key }) {
                guard existing.outcome == .completed else { throw StoreError.conflict }
                if page == nil && quote.isEmpty { return }
                guard let journalID = existing.journalID,
                      let entry = file.entries.first(where: { $0.id == journalID }),
                      entry.kind == .reading, entry.subject == routine.bookTitle,
                      entry.page == page, entry.note == quote,
                      DayRoutine.dayKey(entry.day(in: calendar.timeZone), calendar: calendar) == key else {
                    throw StoreError.conflict
                }
                return
            }
            guard file.state.routines.first(where: { $0.id == routine.id }) == routine else { throw StoreError.conflict }
            guard (routine.isOnDemand && routine.isActive(on: key)) || file.state.isScheduled(routine, on: date, calendar: calendar)
            else { throw StoreError.unavailableRoutineDay }
            var journalID: UUID?
            if page != nil || !quote.isEmpty {
                guard routine.isReading else { throw StoreError.invalidEntry }
                let entry = JournalEntry(day: date, kind: .reading, subject: routine.bookTitle, note: quote, page: page,
                                         createdAt: now, timeZone: calendar.timeZone)
                guard entry.isValid else { throw StoreError.invalidEntry }
                file.entries.append(entry)
                journalID = entry.id
            }
            file.state.checks.append(RoutineCheck(routineID: routine.id, day: key, journalID: journalID, snapshot: routine))
        }.state
    }

    static func recordMissedRoutine(_ routine: DayRoutine, on date: Date, reason: String, deferTo target: Date?) throws -> RoutineState {
        try recordMissedRoutine(routine, on: date, reason: reason, deferTo: target, at: fileURL())
    }

    static func recordMissedRoutine(_ routine: DayRoutine, on date: Date, reason: String, deferTo target: Date?,
                                    at url: URL, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) throws -> RoutineState {
        let key = DayRoutine.dayKey(date, calendar: calendar)
        let destination = target.map { DayRoutine.dayKey($0, calendar: calendar) }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let missed = RoutineCheck(routineID: routine.id, day: key, journalID: nil, snapshot: routine,
                                  outcome: target == nil ? .skipped : .deferred, reason: trimmed.isEmpty ? nil : trimmed,
                                  deferredToDay: destination)
        guard missed.isValid, key <= DayRoutine.dayKey(now, calendar: calendar) else { throw StoreError.unavailableRoutineDay }
        return try change(at: url) { file in
            if let existing = file.state.check(routine, on: date, calendar: calendar) {
                guard existing.outcome == missed.outcome, existing.reason == missed.reason,
                      existing.deferredToDay == destination else { throw StoreError.conflict }
                return
            }
            guard file.state.routines.first(where: { $0.id == routine.id }) == routine else { throw StoreError.conflict }
            guard file.state.isScheduled(routine, on: date, calendar: calendar) else { throw StoreError.unavailableRoutineDay }
            if let destination {
                guard routine.isActive(on: destination) else { throw StoreError.unavailableRoutineDay }
                guard !file.state.checks.contains(where: { $0.routineID == routine.id && $0.day == destination })
                else { throw RoutineDayError.destinationRecorded }
            }
            file.state.checks.append(missed)
        }.state
    }

    static func undoRoutineCheck(_ original: RoutineCheck) throws -> RoutineState {
        try undoRoutineCheck(original, at: fileURL())
    }

    static func undoRoutineCheck(_ original: RoutineCheck, at url: URL) throws -> RoutineState {
        try change(at: url) { file in
            guard let index = file.state.checks.firstIndex(where: { $0.routineID == original.routineID && $0.day == original.day })
            else { return }
            guard file.state.checks[index] == original else { throw StoreError.conflict }
            if let target = original.deferredToDay,
               file.state.checks.contains(where: { $0.routineID == original.routineID && $0.day == target }) {
                throw RoutineDayError.destinationHasHistory
            }
            // The user may have independently edited the linked book entry since checking the activity.
            file.state.checks.remove(at: index)
        }.state
    }

}

private enum ReadingDayError: LocalizedError {
    case futureDay

    var errorDescription: String? { "읽은 날은 오늘까지 체크할 수 있어요." }
}

private enum RoutineDayError: LocalizedError {
    case destinationRecorded, destinationHasHistory

    var errorDescription: String? {
        switch self {
        case .destinationRecorded: "선택한 날짜에 이 활동의 기록이 있어요. 다른 날을 골라 주세요."
        case .destinationHasHistory: "이월한 날에 남긴 기록을 먼저 취소해 주세요."
        }
    }
}
