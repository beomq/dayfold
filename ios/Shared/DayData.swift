import Foundation

enum EventCategory: String, CaseIterable, Codable, Identifiable {
    case work, project, exercise, personal, date
    var id: Self { self }

    var label: String {
        switch self {
        case .work: return "회사 일"
        case .project: return "개인 프로젝트"
        case .exercise: return "운동"
        case .personal: return "개인 약속"
        case .date: return "데이트"
        }
    }

    var symbol: String {
        switch self {
        case .work: return "briefcase"
        case .project: return "square.stack.3d.up"
        case .exercise: return "figure.run"
        case .personal: return "person.2"
        case .date: return "heart"
        }
    }
}

enum WorkoutCheckIn: String, CaseIterable, Codable, Identifiable {
    case completed, partial, rest
    var id: Self { self }

    var label: String {
        switch self {
        case .completed: return "다 했어요"
        case .partial: return "조금 했어요"
        case .rest: return "오늘은 쉬었어요"
        }
    }

    var symbol: String {
        switch self {
        case .completed: return "shoe.fill"
        case .partial: return "shoe"
        case .rest: return "cup.and.saucer.fill"
        }
    }
}

struct WorkoutRecord: Codable, Equatable {
    static let minuteRange = 1...10_080
    static let manualActivities = ["달리기", "걷기", "근력 운동", "자전거", "수영", "등산", "요가", "필라테스",
                                   "고강도 인터벌 트레이닝", "코어 운동", "축구", "농구", "테니스", "기타 운동"]

    var goalMinutes: Int? = nil
    var actualMinutes: Int? = nil
    var healthWorkoutID: String? = nil
    var manualActivityName: String? = nil
    var healthMetrics: HealthWorkoutMetrics? = nil

    var activityName: String? { healthMetrics?.activityName ?? manualActivityName }
}

struct HealthWorkoutMetrics: Codable, Equatable {
    var activityName: String
    var durationSeconds: Double
    var kilocalories: Double? = nil
    var distanceMeters: Double? = nil
    var averageHeartRate: Double? = nil

    var minutes: Int? {
        guard durationSeconds.isFinite, durationSeconds > 0,
              let rounded = Int(exactly: (durationSeconds / 60).rounded()),
              WorkoutRecord.minuteRange.contains(max(1, rounded)) else { return nil }
        return max(1, rounded)
    }

    var isValid: Bool {
        !activityName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && minutes != nil &&
        [kilocalories, distanceMeters].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 } &&
        (averageHeartRate.map { $0.isFinite && $0 > 0 } ?? true)
    }
}

struct DayEvent: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var category: EventCategory
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String
    var notes: String
    var external: Bool = false
    var workout: WorkoutRecord? = nil
    var isFree: Bool? = nil
    var checkIn: WorkoutCheckIn? = nil
    var checkInReminder: Bool? = nil
    // Health-originated calendar rows stay in protected storage even after a manual edit.
    var fromHealthImport: Bool? = nil
}

private struct DayDataError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A file saved by a later Dayfold. Only an app update helps, reading it again does not.
struct NewerFormatError: LocalizedError {
    let errorDescription: String?
}

private struct StoreHeader: Decodable { let version: Int }
private struct LegacyCalendar: Codable {
    let version: Int
    var events: [DayEvent]
}

private struct StoredCalendar: Codable {
    var version = 2
    var events: [StoredEvent]
    var healthSnapshotID: UUID?
}

private struct LinkedWorkout: Codable {
    let actualMinutes: Int
    let healthWorkoutID: String
    let metrics: HealthWorkoutMetrics?
}

private struct WorkoutSnapshot: Codable {
    var links: [String: LinkedWorkout] = [:]
    var imported: [Int: StoredEvent] = [:]

    func events(merging visible: [StoredEvent], in calendar: Calendar) throws -> [DayEvent] {
        let count = visible.count + imported.count
        guard imported.keys.allSatisfy({ (0..<count).contains($0) }) else {
            throw DayDataError("기기의 운동 기록 순서를 읽을 수 없습니다.")
        }
        var publicRows = visible.makeIterator()
        return try (0..<count).map { index in
            if let privateRow = imported[index] {
                var event = try privateRow.resolved(in: calendar)
                event.fromHealthImport = true
                return event
            }
            guard let row = publicRows.next() else { throw DayDataError("기기의 운동 기록 순서를 읽을 수 없습니다.") }
            var event = try row.resolved(in: calendar)
            if let linked = links[event.id] {
                event.workout = WorkoutRecord(goalMinutes: row.workout?.goalMinutes,
                                              actualMinutes: linked.actualMinutes, healthWorkoutID: linked.healthWorkoutID,
                                              manualActivityName: row.workout?.manualActivityName, healthMetrics: linked.metrics)
            }
            return event
        }
    }
}

// All-day boundaries are Gregorian calendar dates, independent of the device's time zone.
private struct CivilDay: Codable {
    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date, in calendar: Calendar) {
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    func start(in calendar: Calendar) throws -> Date {
        let parts = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: parts),
              calendar.dateComponents([.year, .month, .day], from: date) == parts else {
            throw DayDataError("이 시간대에서 종일 일정의 날짜를 표시할 수 없습니다.")
        }
        return calendar.startOfDay(for: date)
    }
}

private enum StoredInterval: Codable {
    case allDay(start: CivilDay, end: CivilDay)
    case timed(start: Date, end: Date)
}

private struct StoredEvent: Codable {
    let id: String
    let title: String
    let category: EventCategory
    let interval: StoredInterval
    let location: String
    let notes: String
    let external: Bool
    let workout: WorkoutRecord?
    var checkIn: WorkoutCheckIn?
    let checkInReminder: Bool?

    init(_ event: DayEvent, in calendar: Calendar) throws {
        id = event.id
        title = event.title
        category = event.category
        location = event.location
        notes = event.notes
        external = event.external
        checkIn = event.checkIn
        checkInReminder = event.checkInReminder
        if event.fromHealthImport != true, let record = event.workout, record.healthWorkoutID != nil {
            workout = record.goalMinutes != nil || record.manualActivityName != nil
                ? WorkoutRecord(goalMinutes: record.goalMinutes, manualActivityName: record.manualActivityName) : nil
        } else {
            workout = event.workout
        }
        if event.allDay {
            guard calendar.startOfDay(for: event.start) == event.start,
                  calendar.startOfDay(for: event.end) == event.end else {
                throw DayDataError("종일 일정의 시작과 종료는 날짜 경계여야 합니다.")
            }
            interval = .allDay(start: CivilDay(event.start, in: calendar), end: CivilDay(event.end, in: calendar))
        } else {
            interval = .timed(start: event.start, end: event.end)
        }
    }

    func resolved(in calendar: Calendar) throws -> DayEvent {
        let start: Date, end: Date, allDay: Bool
        switch interval {
        case let .allDay(first, until):
            (start, end, allDay) = (try first.start(in: calendar), try until.start(in: calendar), true)
        case let .timed(first, until):
            (start, end, allDay) = (first, until, false)
        }
        return DayEvent(id: id, title: title, category: category, start: start, end: end,
                        allDay: allDay, location: location, notes: notes, external: external, workout: workout,
                        checkIn: checkIn, checkInReminder: checkInReminder)
    }
}

private struct WebBackup: Decodable {
    var version: Int
    var timeZone: String
    var events: [WebEvent]
}

private struct WebEvent: Decodable {
    var id: String
    var title: String
    var category: EventCategory
    var start: String
    var end: String
    var allDay: Bool
    var location: String
    var notes: String
    var source: String
}

struct DayStore {
    private static let writerLock = NSLock()

    private static var groupID: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DayfoldAppGroup") as? String,
              value.hasPrefix("group."), !value.contains("$") else { return nil }
        return value
    }

    static var defaults: UserDefaults? {
        guard let groupID,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil else { return nil }
        return UserDefaults(suiteName: groupID)
    }

    private static func fileURL() throws -> URL {
#if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["DAYFOLD_UI_TEST_EVENTS"], let token = UUID(uuidString: value) {
            return FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-events-test-\(token.uuidString).json")
        }
#endif
        guard let groupID,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            throw DayDataError("앱과 위젯의 공유 저장소를 열 수 없습니다. App Groups 설정을 확인해 주세요.")
        }
        return container.appendingPathComponent("dayfold-events-v1.json")
    }

    static func load(includingLinkedWorkouts: Bool = true) throws -> [DayEvent] {
        try load(from: fileURL(), includingLinkedWorkouts: includingLinkedWorkouts)
    }

    static func save(_ events: [DayEvent], replacing expected: [DayEvent]? = nil) throws {
        try save(events, to: fileURL(), replacing: expected)
    }

    private static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private enum CalendarFile {
        case legacy(LegacyCalendar)
        case current(StoredCalendar)

        init?(from url: URL) throws {
            let decoder = JSONDecoder()
            do {
                let data = try Data(contentsOf: url)
                switch try decoder.decode(StoreHeader.self, from: data).version {
                case 1: self = .legacy(try decoder.decode(LegacyCalendar.self, from: data))
                case 2: self = .current(try decoder.decode(StoredCalendar.self, from: data))
                default: throw NewerFormatError(errorDescription: "이 버전의 일정 파일을 열 수 없습니다. 앱을 업데이트해 주세요.")
                }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return nil
            } catch is DecodingError {
                throw DayDataError("기기의 일정 파일을 읽을 수 없습니다. 기존 파일을 보존했습니다.")
            }
        }

        func events(in calendar: Calendar, linkedWorkoutsAt url: URL?) throws -> [DayEvent] {
            let events: [DayEvent]
            switch self {
            case .legacy(let saved):
                try validate(saved.events)
                events = try saved.events.map { try resolveLegacy($0, in: calendar) }
            case .current(let saved):
                let snapshot = try url.map { try loadWorkoutSnapshot(for: saved.healthSnapshotID, calendarURL: $0) } ?? WorkoutSnapshot()
                events = try snapshot.events(merging: saved.events, in: calendar)
            }
            try validate(events)
            return events
        }

        func recording(_ result: WorkoutCheckIn, at index: Int) throws -> Data {
            switch self {
            case .legacy(var saved):
                saved.events[index].checkIn = result
                return try JSONEncoder().encode(saved)
            case .current(var saved):
                saved.events[index].checkIn = result
                return try JSONEncoder().encode(saved)
            }
        }
    }

    static func load(from url: URL, timeZone: TimeZone = .current,
                     includingLinkedWorkouts: Bool = true) throws -> [DayEvent] {
        try CalendarFile(from: url)?.events(in: gregorian(in: timeZone),
                                            linkedWorkoutsAt: includingLinkedWorkouts ? url : nil) ?? []
    }

    @discardableResult
    static func recordCheckIn(_ result: WorkoutCheckIn, eventID: String, notificationEnd: Date? = nil,
                              now: Date = Date()) throws -> Bool {
        try recordCheckIn(result, eventID: eventID, notificationEnd: notificationEnd, now: now, at: fileURL())
    }

    @discardableResult
    static func recordCheckIn(_ result: WorkoutCheckIn, eventID: String, notificationEnd: Date? = nil,
                              now: Date = Date(), at url: URL) throws -> Bool {
        writerLock.lock()
        defer { writerLock.unlock() }
        guard let file = try CalendarFile(from: url) else { return false }
        // Notification actions can run while the linked HealthKit snapshot is locked.
        let calendar = gregorian(in: .current)
        let events = try file.events(in: calendar, linkedWorkoutsAt: nil)
        guard let index = events.firstIndex(where: { $0.id == eventID }) else {
            guard notificationEnd == nil else { return false }
            var all = try file.events(in: calendar, linkedWorkoutsAt: url)
            guard let offset = all.firstIndex(where: { $0.id == eventID && $0.fromHealthImport == true }),
                  all[offset].category == .exercise, !all[offset].external, all[offset].start <= now,
                  all[offset].checkIn != result else { return false }
            all[offset].checkIn = result
            try publish(all, to: url, in: calendar)
            return true
        }
        let event = events[index]
        guard !event.external, event.category == .exercise, event.start <= now,
              event.checkIn != result else { return false }
        if let notificationEnd {
            guard event.checkInReminder == true, !event.allDay, event.end == notificationEnd,
                  event.end <= now, event.checkIn == nil else { return false }
        }
        try file.recording(result, at: index).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    private static func resolveLegacy(_ event: DayEvent, in calendar: Calendar) throws -> DayEvent {
        guard event.allDay else { return event }
        if calendar.startOfDay(for: event.start) == event.start, calendar.startOfDay(for: event.end) == event.end {
            return event
        }
        var resolved = event
        // V1 stored only instants. The first local calendar date and the length in
        // civil days are the recoverable values when the original zone is unknown.
        resolved.start = calendar.startOfDay(for: event.start)
        let days = max(1, ((event.end.timeIntervalSince(event.start)) / 86_400).rounded())
        guard let count = Int(exactly: days),
              let end = calendar.date(byAdding: .day, value: count, to: resolved.start) else {
            throw DayDataError("예전 종일 일정의 기간을 변환할 수 없습니다.")
        }
        resolved.end = calendar.startOfDay(for: end)
        return resolved
    }

    static func save(_ events: [DayEvent], to url: URL, timeZone: TimeZone = .current,
                     replacing expected: [DayEvent]? = nil) throws {
        // The app writes; widgets only read. Serialize the prepare/publish/cleanup sequence.
        writerLock.lock()
        defer { writerLock.unlock() }
        try validate(events)
        // Also protect an unreadable prior file if a write is requested after a load error.
        let current = try load(from: url, timeZone: timeZone)
        if let expected, expected != current {
            throw DayDataError("일정이 변경되었습니다. 최신 일정을 다시 열어 주세요.")
        }
        // Health-derived titles and timestamps stay in the protected snapshot after an edit.
        let privateIDs = Set(current.lazy.filter { $0.fromHealthImport == true }.map(\.id))
        let protectedEvents = events.map { event in
            guard privateIDs.contains(event.id), event.fromHealthImport != true else { return event }
            var privateEvent = event
            privateEvent.fromHealthImport = true
            return privateEvent
        }
        try publish(protectedEvents, to: url, in: gregorian(in: timeZone))
    }

    private static func publish(_ events: [DayEvent], to url: URL, in calendar: Calendar) throws {
        var stored: [StoredEvent] = []
        var snapshot = WorkoutSnapshot()
        for (index, event) in events.enumerated() {
            let row = try StoredEvent(event, in: calendar)
            if event.fromHealthImport == true {
                snapshot.imported[index] = row
                continue
            }
            stored.append(row)
            if let record = event.workout, let id = record.healthWorkoutID, let actual = record.actualMinutes {
                snapshot.links[event.id] = LinkedWorkout(actualMinutes: actual, healthWorkoutID: id, metrics: record.healthMetrics)
            }
        }
        let snapshotID = snapshot.links.isEmpty && snapshot.imported.isEmpty ? nil : UUID()
        let data = try JSONEncoder().encode(StoredCalendar(events: stored, healthSnapshotID: snapshotID))
        let directory = healthDirectory(for: url)
        // Publish the pointer only after the protected, backup-excluded snapshot exists.
        // The ordinary backup restores manually created events and goals.
        var pending: URL?
        do {
            if let snapshotID {
                var folder = directory
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var policy = URLResourceValues()
                policy.isExcludedFromBackup = true
                try folder.setResourceValues(policy)
                var snapshotURL = folder.appendingPathComponent(snapshotID.uuidString)
                pending = snapshotURL
                try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: [.atomic, .completeFileProtection])
                try snapshotURL.setResourceValues(policy)
            }
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            if let pending { try? FileManager.default.removeItem(at: pending) }
            throw error
        }
        // Also remove any unpublished snapshots left by an interrupted earlier save.
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files {
                if let id = UUID(uuidString: file.lastPathComponent), id != snapshotID {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    private static func healthDirectory(for calendarURL: URL) -> URL {
        calendarURL.appendingPathExtension("workouts")
    }

    private static func loadWorkoutSnapshot(for id: UUID?, calendarURL: URL) throws -> WorkoutSnapshot {
        guard let id else { return WorkoutSnapshot() }
        let file = healthDirectory(for: calendarURL).appendingPathComponent(id.uuidString)
        do {
            let data = try Data(contentsOf: file)
            let decoder = JSONDecoder()
            if let snapshot = try? decoder.decode(WorkoutSnapshot.self, from: data) { return snapshot }
            return WorkoutSnapshot(links: try decoder.decode([String: LinkedWorkout].self, from: data))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return WorkoutSnapshot()
        } catch is DecodingError {
            throw DayDataError("기기의 운동 기록을 읽을 수 없습니다. 기존 파일을 보존했습니다.")
        }
    }

    private static func validate(_ event: DayEvent) throws {
        guard !event.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              event.id.hasPrefix("device:") == event.external else {
            throw DayDataError("일정 식별자 또는 출처가 올바르지 않습니다.")
        }
        guard !event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DayDataError("일정 제목을 입력해 주세요.")
        }
        guard event.start.timeIntervalSinceReferenceDate.isFinite, event.end.timeIntervalSinceReferenceDate.isFinite,
              event.end > event.start else { throw DayDataError("종료는 시작보다 늦어야 합니다.") }
        if event.checkIn != nil || event.checkInReminder == true {
            guard event.category == .exercise, !event.external else {
                throw DayDataError("직접 만든 운동 일정에만 체크인을 기록할 수 있습니다.")
            }
            if event.checkInReminder == true && event.allDay {
                throw DayDataError("체크인 알림을 받을 운동의 종료 시각을 정해 주세요.")
            }
        }
        if let workout = event.workout {
            let minutes = [workout.goalMinutes, workout.actualMinutes].compactMap { $0 }
            let named = workout.manualActivityName.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard event.category == .exercise, !event.external, named != false, !minutes.isEmpty || named == true,
                  minutes.allSatisfy(WorkoutRecord.minuteRange.contains) else {
                throw DayDataError("운동 일정에 목표 또는 실제 시간을 1~10,080분으로 입력해 주세요.")
            }
            if let link = workout.healthWorkoutID {
                guard workout.actualMinutes != nil, UUID(uuidString: link) != nil else {
                    throw DayDataError("연결할 운동 기록과 실제 운동 시간을 확인해 주세요.")
                }
            }
            if let metrics = workout.healthMetrics {
                guard metrics.isValid, workout.healthWorkoutID != nil, workout.actualMinutes == metrics.minutes else {
                    throw DayDataError("건강 운동 연결과 측정값을 확인해 주세요.")
                }
            }
        }
    }

    private static func validate(_ events: [DayEvent]) throws {
        var ids = Set<String>()
        var linkedWorkouts = Set<UUID>()
        for event in events {
            try validate(event)
            guard ids.insert(event.id).inserted else { throw DayDataError("같은 식별자의 일정이 여러 개 있습니다.") }
            if let link = event.workout?.healthWorkoutID, let uuid = UUID(uuidString: link),
               !linkedWorkouts.insert(uuid).inserted {
                throw DayDataError("이미 다른 일정에 연결한 운동 기록입니다.")
            }
        }
    }

    private static func webDateFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        formatter.isLenient = false
        return formatter
    }

    private static func parse(_ text: String, using formatter: DateFormatter) throws -> Date {
        guard text.utf8.count == 16, let date = formatter.date(from: text),
              formatter.string(from: date) == text else {
            throw DayDataError("파일에 올바르지 않은 날짜 또는 시간이 있습니다.")
        }
        // Browser Date uses the earlier occurrence when a local hour repeats.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        guard let first = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date,
                                        matchingPolicy: .strict, repeatedTimePolicy: .first) else {
            throw DayDataError("파일에 해당 시간대에서 사용할 수 없는 시간이 있습니다.")
        }
        return first
    }

    static func importing(_ data: Data, into events: [DayEvent], timeZone: TimeZone = .current) throws -> [DayEvent] {
        guard let backup = try? JSONDecoder().decode(WebBackup.self, from: data), backup.version == 1,
              let zone = TimeZone(identifier: backup.timeZone) else {
            throw DayDataError("Dayfold 웹에서 내보낸 버전 1 일정 파일과 시간대를 확인해 주세요.")
        }
        try validate(events)
        let timed = webDateFormatter(timeZone: zone)
        let civil = webDateFormatter(timeZone: .gmt)
        let utc = gregorian(in: .gmt)
        let local = gregorian(in: timeZone)
        func boundary(_ text: String, allDay: Bool) throws -> Date {
            guard allDay else { return try parse(text, using: timed) }
            guard text.hasSuffix("T00:00") else {
                throw DayDataError("종일 일정의 시작과 종료는 날짜 경계여야 합니다.")
            }
            // Read the civil date independently of zones whose clock jumps at midnight.
            let day = CivilDay(try parse(text, using: civil), in: utc)
            return try day.start(in: local)
        }
        let existingIDs = Set(events.map(\.id))
        var imported: [String: DayEvent] = [:]
        var merged = events
        for row in backup.events {
            guard row.source == "local" else { throw DayDataError("웹에서 직접 작성한 일정만 가져올 수 있습니다.") }
            let event = DayEvent(id: row.id, title: row.title, category: row.category,
                                 start: try boundary(row.start, allDay: row.allDay), end: try boundary(row.end, allDay: row.allDay),
                                 allDay: row.allDay, location: row.location, notes: row.notes)
            try validate(event)
            if let earlier = imported[event.id] {
                guard earlier == event else { throw DayDataError("파일 안에 같은 식별자로 내용이 다른 일정이 있습니다.") }
                continue
            }
            imported[event.id] = event
            if !existingIDs.contains(event.id) { merged.append(event) }
        }
        return merged
    }
}

enum AgendaLogic {
    static func previousNote(in events: [DayEvent], category: EventCategory, title: String,
                             before: Date, excluding id: String?) -> DayEvent? {
        func normalized(_ value: String) -> String {
            value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        }
        let key = normalized(title)
        guard !key.isEmpty else { return nil }
        let cutoff = min(before, Date())
        return events.lazy.filter { event in
            !event.external && event.id != id && event.category == category && event.end <= cutoff
                && normalized(event.title) == key && !event.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.max { ($0.end, $0.start, $0.id) < ($1.end, $1.start, $1.id) }
    }

    static func widgetWindowEnd(on date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.date(byAdding: .day, value: 30, to: calendar.startOfDay(for: date))!
    }

    static func widgetEvents(_ events: [DayEvent], at date: Date, calendar: Calendar = .autoupdatingCurrent)
        -> (next: DayEvent?, today: [DayEvent]) {
        let end = widgetWindowEnd(on: date, calendar: calendar)
        let tomorrow = calendar.dateInterval(of: .day, for: date)!.end
        var leading: [DayEvent] = []
        leading.reserveCapacity(3)
        // All ongoing and remaining events for today rank ahead of tomorrow's.
        for event in events where event.end > date && event.start < end {
            if leading.count == 3 {
                guard precedes(event, leading[2], at: date) else { continue }
                leading.removeLast()
            }
            let index = leading.firstIndex { precedes(event, $0, at: date) } ?? leading.endIndex
            leading.insert(event, at: index)
        }
        return (leading.first, Array(leading.prefix { $0.start < tomorrow }))
    }

    private static func precedes(_ lhs: DayEvent, _ rhs: DayEvent, at date: Date) -> Bool {
        let lhsActive = lhs.start <= date
        let rhsActive = rhs.start <= date
        if lhsActive != rhsActive { return lhsActive }
        if lhsActive && lhs.allDay != rhs.allDay { return !lhs.allDay }
        if lhsActive && lhs.end != rhs.end { return lhs.end < rhs.end }
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.end != rhs.end { return lhs.end < rhs.end }
        return lhs.id < rhs.id
    }

    static func widgetReloadDate(now: Date, lastEntry: Date, hasSelectedCalendars: Bool, unavailable: Bool) -> Date {
        if unavailable { return now.addingTimeInterval(15 * 60) }
        // Local changes request a reload on save. External edits can arrive while the app is closed.
        let coverageEnd = lastEntry > now ? lastEntry : Calendar.autoupdatingCurrent.dateInterval(of: .day, for: now)!.end
        return hasSelectedCalendars ? min(now.addingTimeInterval(3600), coverageEnd) : coverageEnd
    }

    static func timelineDates(_ events: [DayEvent], from now: Date) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var dates: Set<Date> = [now]
        for offset in 1...2 {
            if let midnight = calendar.date(byAdding: .day, value: offset, to: today) { dates.insert(midnight) }
        }
        let horizon = dates.max() ?? now
        for event in events {
            if event.start > now && event.start <= horizon { dates.insert(event.start) }
            if event.end > now && event.end <= horizon { dates.insert(event.end) }
        }
        return Array(dates.sorted().prefix(48))
    }
}
