import Foundation
import XCTest
@testable import Dayfold

final class DayDataTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval) -> DayEvent {
        DayEvent(id: id, title: id, category: .work, start: now.addingTimeInterval(start),
                 end: now.addingTimeInterval(end), allDay: false, location: "", notes: "")
    }

    private func row(_ id: String) -> [String: Any] {
        ["id": id, "title": "프로젝트 회의", "category": "project",
         "start": "2026-12-02T09:00", "end": "2026-12-02T10:00", "allDay": false,
         "location": "회의실", "notes": "시안 검토", "source": "local"]
    }

    private func exported(_ rows: [[String: Any]], zone: String = "Asia/Seoul", version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": version, "timeZone": zone, "events": rows])
    }

    func testStorageRoundTripAndFailuresPreserveExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("events.json")
        let original = [event("created", -60, 120)]
        XCTAssertEqual(try DayStore.load(from: file), [])
        try DayStore.save(original, to: file)
        XCTAssertEqual(try DayStore.load(from: file), original)
        XCTAssertThrowsError(try DayStore.save(original + original, to: file))
        XCTAssertEqual(try DayStore.load(from: file), original)
        let broken = Data("broken".utf8)
        try broken.write(to: file)
        XCTAssertThrowsError(try DayStore.load(from: file))
        XCTAssertThrowsError(try DayStore.save([], to: file))
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }

    func testWorkoutKeepsHealthDataOutOfTheCalendarBackupAndRestoresManualValues() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("agenda.json")
        let sidecars = file.appendingPathExtension("workouts")
        let legacyV2 = """
        {"version":2,"events":[{"id":"walk","title":"점심 산책","category":"exercise","interval":{"timed":{"start":0,"end":3600}},"location":"","notes":"","external":false}]}
        """
        try Data(legacyV2.utf8).write(to: file)
        var walk = try XCTUnwrap(DayStore.load(from: file).first)
        XCTAssertNil(walk.workout)
        func isBackupExcluded(_ url: URL) throws -> Bool {
            try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        }
        let ordinaryFileWasExcluded = try isBackupExcluded(file)
        let workoutID = UUID().uuidString
        var manual = walk
        manual.id = "manual"
        manual.workout = WorkoutRecord(actualMinutes: 19)
        manual.workout?.manualActivityName = "걷기"
        walk.workout = WorkoutRecord(goalMinutes: 30, actualMinutes: 34, healthWorkoutID: workoutID)
        walk.workout?.manualActivityName = "걷기"
        walk.workout?.healthMetrics = HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 2_032,
                                                           kilocalories: 279, distanceMeters: 4_917,
                                                           averageHeartRate: 135)
        try DayStore.save([walk, manual], to: file)
        XCTAssertEqual(try DayStore.load(from: file), [walk, manual])
        XCTAssertEqual(walk.workout?.activityName, "달리기")
        XCTAssertEqual(try isBackupExcluded(file), ordinaryFileWasExcluded)
        XCTAssertTrue(try isBackupExcluded(sidecars))
        let firstSnapshot = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: sidecars, includingPropertiesForKeys: nil).first)
        XCTAssertTrue(try isBackupExcluded(firstSnapshot))
        let mainData = try Data(contentsOf: file)
        let calendarText = String(decoding: mainData, as: UTF8.self)
        XCTAssertFalse(calendarText.contains(workoutID))
        for key in ["healthMetrics", "durationSeconds", "kilocalories", "distanceMeters", "averageHeartRate"] {
            XCTAssertFalse(calendarText.contains(key), key)
        }
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: mainData) as? [String: Any])
        let records = try XCTUnwrap(archive["events"] as? [[String: Any]])
        let backedUpWorkout = try XCTUnwrap(records.first(where: { $0["id"] as? String == "walk" })?["workout"] as? [String: Any])
        XCTAssertEqual(Set(backedUpWorkout.keys), ["goalMinutes", "manualActivityName"])
        XCTAssertEqual(backedUpWorkout["goalMinutes"] as? Int, 30)
        XCTAssertEqual(backedUpWorkout["manualActivityName"] as? String, "걷기")
        let restoreURL = dir.appendingPathComponent("restored.json")
        try mainData.write(to: restoreURL)
        var restoredWalk = walk
        restoredWalk.workout = WorkoutRecord(goalMinutes: 30, manualActivityName: "걷기")
        XCTAssertEqual(try DayStore.load(from: file, includingLinkedWorkouts: false), [restoredWalk, manual])
        XCTAssertEqual(try DayStore.load(from: restoreURL), [restoredWalk, manual])
        walk.notes = "다음에는 강변 코스"
        try DayStore.save([walk, manual], to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstSnapshot.path))
        let next = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: sidecars, includingPropertiesForKeys: nil).first)
        XCTAssertTrue(try isBackupExcluded(next))
        try DayStore.save([manual], to: file)
        XCTAssertEqual(try DayStore.load(from: file), [manual])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: sidecars.path).isEmpty)
    }

    private func withWorkoutStore(_ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try run(directory.appendingPathComponent("calendar.json"))
    }

    private func importedWorkout(_ id: String, start: TimeInterval) -> DayEvent {
        var item = event(id, start, start + 1_800)
        item.category = .exercise
        item.title = "보호할 운동 " + id
        item.notes = "운동에서 가져온 메모 " + id
        item.location = "운동 장소 " + id
        item.fromHealthImport = true
        item.workout = WorkoutRecord(actualMinutes: 30, healthWorkoutID: UUID().uuidString,
                                     healthMetrics: HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 1_800))
        return item
    }

    func testSubsequentEditCannotExposeAnImportedHealthWorkout() throws {
        try withWorkoutStore { url in
            let imported = importedWorkout("running", start: -8_000)
            try DayStore.save([imported], to: url)
            var edited = imported
            edited.notes = "수정한 메모"
            edited.fromHealthImport = nil
            try DayStore.save([edited], to: url, replacing: [imported])
            XCTAssertTrue(try DayStore.load(from: url, includingLinkedWorkouts: false).isEmpty)
            XCTAssertEqual(try DayStore.load(from: url).first?.fromHealthImport, true)
        }
    }

    func testStandaloneHealthImportsKeepOrderButLeaveNoCalendarOrWidgetDetails() throws {
        try withWorkoutStore { file in
            let first = importedWorkout("health-one", start: -8_000)
            var second = importedWorkout("health-two", start: -3_500)
            let meeting = event("meeting", -700, -200)
            let lunch = event("lunch", -10, 100)
            var events = [first, meeting, second, lunch]
            try DayStore.save(events, to: file)
            XCTAssertEqual(try DayStore.load(from: file), events)
            let publicData = try Data(contentsOf: file)
            let publicText = String(decoding: publicData, as: UTF8.self)
            for item in [first, second] {
                let healthID = try XCTUnwrap(item.workout?.healthWorkoutID)
                for field in [item.id, healthID, item.title, item.location, item.notes,
                              String(Int(item.start.timeIntervalSinceReferenceDate)), String(Int(item.end.timeIntervalSinceReferenceDate))] {
                    XCTAssertFalse(publicText.contains(field), field)
                }
            }
            XCTAssertEqual(try DayStore.load(from: file, includingLinkedWorkouts: false), [meeting, lunch])
            let restored = file.deletingLastPathComponent().appendingPathComponent("restored.json")
            try publicData.write(to: restored)
            XCTAssertEqual(try DayStore.load(from: restored), [meeting, lunch])

            XCTAssertTrue(try DayStore.recordCheckIn(.partial, eventID: second.id, now: now, at: file))
            second.checkIn = .partial
            events[2] = second
            XCTAssertEqual(try DayStore.load(from: file), events)
            XCTAssertFalse(try DayStore.recordCheckIn(.partial, eventID: second.id, now: now, at: file))
            let reordered = [second, lunch, first, meeting]
            try DayStore.save(reordered, to: file, replacing: events)
            XCTAssertEqual(try DayStore.load(from: file), reordered)
            XCTAssertEqual(try DayStore.load(from: file, includingLinkedWorkouts: false), [lunch, meeting])
        }
    }

    func testDamagedPrivateWorkoutStoreProtectsSavesAndPublicNotificationCanStillCheckIn() throws {
        try withWorkoutStore { file in
            let privateEvent = importedWorkout("imported", start: -5_000)
            var walk = event("planned-walk", -2_000, -100)
            walk.category = .exercise
            walk.checkInReminder = true
            try DayStore.save([privateEvent, walk], to: file)
            let directory = file.appendingPathExtension("workouts")
            let snapshot = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
            let original = try Data(contentsOf: snapshot)
            let publicData = try Data(contentsOf: file)
            let broken = Data("unreadable".utf8)
            try broken.write(to: snapshot)
            XCTAssertThrowsError(try DayStore.load(from: file))
            XCTAssertThrowsError(try DayStore.save([walk], to: file))
            XCTAssertEqual(try Data(contentsOf: file), publicData)
            XCTAssertTrue(try DayStore.recordCheckIn(.completed, eventID: walk.id, notificationEnd: walk.end,
                                                     now: now, at: file))
            XCTAssertEqual(try Data(contentsOf: snapshot), broken)
            walk.checkIn = .completed
            XCTAssertEqual(try DayStore.load(from: file, includingLinkedWorkouts: false), [walk])
            try original.write(to: snapshot)
            XCTAssertEqual(try DayStore.load(from: file), [privateEvent, walk])
        }
    }

    func testFlatHealthLinkSnapshotFromPreviousVersionsIsRestoredBeforeSaving() throws {
        try withWorkoutStore { file in
            let linkID = UUID().uuidString
            let snapshotID = UUID().uuidString
            var planned = event("old-plan", -3_600, -1_800)
            planned.category = .exercise
            planned.workout = WorkoutRecord(goalMinutes: 40)
            let times = ["start": planned.start.timeIntervalSinceReferenceDate, "end": planned.end.timeIntervalSinceReferenceDate]
            let row: [String: Any] = ["id": planned.id, "title": planned.title, "category": "exercise",
                                      "interval": ["timed": times], "location": "", "notes": "", "external": false,
                                      "workout": ["goalMinutes": 40]]
            let calendar: [String: Any] = ["version": 2, "healthSnapshotID": snapshotID, "events": [row]]
            let oldLinks: [String: [String: Any]] = [planned.id: ["actualMinutes": 30, "healthWorkoutID": linkID]]
            let directory = file.appendingPathExtension("workouts")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: calendar).write(to: file)
            try JSONSerialization.data(withJSONObject: oldLinks).write(to: directory.appendingPathComponent(snapshotID))
            XCTAssertEqual(try DayStore.load(from: file, includingLinkedWorkouts: false), [planned])
            planned.workout?.actualMinutes = 30
            planned.workout?.healthWorkoutID = linkID
            XCTAssertEqual(try DayStore.load(from: file), [planned])
            let migrated = [planned, importedWorkout("new", start: -5_500)]
            try DayStore.save(migrated, to: file, replacing: [planned])
            XCTAssertEqual(try DayStore.load(from: file), migrated)
        }
    }

    func testFailureToPublishCalendarKeepsOldWorkoutAndRemovesPreparedSnapshot() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? fm.removeItem(at: dir)
        }
        let file = dir.appendingPathComponent("agenda.json")
        let sidecars = file.appendingPathExtension("workouts")
        var linked = event("달리기", 0, 3000)
        linked.category = .exercise
        linked.workout = WorkoutRecord(actualMinutes: 42, healthWorkoutID: UUID().uuidString)
        try DayStore.save([linked], to: file)
        let original = try Data(contentsOf: file)
        let oldSnapshots = try fm.contentsOfDirectory(atPath: sidecars.path)
        var changed = linked
        changed.notes = "경로 변경"
        // The sidecar directory remains writable, but the calendar cannot be replaced.
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        XCTAssertThrowsError(try DayStore.save([changed], to: file))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: sidecars.path), oldSnapshots)
        XCTAssertEqual(try DayStore.load(from: file), [linked])
    }

    func testInvalidWorkoutOrDuplicateHealthLinkCannotReplaceTheSavedFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("workouts"))
        }
        var walk = event("walk", 0, 3600)
        walk.category = .exercise
        let link = UUID().uuidString
        walk.workout = WorkoutRecord(actualMinutes: 22, healthWorkoutID: link)
        try DayStore.save([walk], to: file)
        var invalid = walk
        invalid.id = "other"
        invalid.workout?.healthWorkoutID = link.lowercased()
        XCTAssertThrowsError(try DayStore.save([walk, invalid], to: file))
        for record in [WorkoutRecord(), WorkoutRecord(goalMinutes: 0), WorkoutRecord(actualMinutes: 10081),
                       WorkoutRecord(healthWorkoutID: link), WorkoutRecord(actualMinutes: 22, healthWorkoutID: "")] {
            invalid.workout = record
            XCTAssertThrowsError(try DayStore.save([invalid], to: file))
        }
        invalid.workout = WorkoutRecord(actualMinutes: 22)
        invalid.workout?.healthMetrics = HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 1_320)
        XCTAssertThrowsError(try DayStore.save([invalid], to: file))
        invalid.workout?.healthWorkoutID = link
        invalid.workout?.healthMetrics?.distanceMeters = -5
        XCTAssertThrowsError(try DayStore.save([invalid], to: file))
        invalid.category = .work
        invalid.workout = WorkoutRecord(goalMinutes: 30)
        XCTAssertThrowsError(try DayStore.save([invalid], to: file))
        XCTAssertEqual(try DayStore.load(from: file), [walk])
    }

    func testPreviousNoteUsesOnlyTheSameActivityAndFinishedLocalSessions() {
        let start = Date().addingTimeInterval(-86400)
        func session(_ id: String, end: TimeInterval, title: String = "퇴근 러닝",
                     category: EventCategory = .exercise, notes: String = "강변", external: Bool = false) -> DayEvent {
            DayEvent(id: id, title: title, category: category, start: start.addingTimeInterval(end - 60),
                     end: start.addingTimeInterval(end), allDay: false, location: "", notes: notes, external: external)
        }
        let sessions = [session("older", end: -20), session("match", end: -10),
                        session("remote", end: -2, external: true), session("other", end: -2, title: "주말 러닝"),
                        session("date", end: -2, category: .date), session("empty", end: -1, notes: " \n"),
                        session("self", end: 0), session("later", end: 2), session("future", end: 86400 * 2)]
        func previous(before date: Date, title: String = "  퇴근  러닝  ") -> String? {
            AgendaLogic.previousNote(in: sessions, category: .exercise, title: title, before: date, excluding: "self")?.id
        }
        XCTAssertEqual(previous(before: start), "match")
        XCTAssertEqual(previous(before: start.addingTimeInterval(-10)), "match")
        XCTAssertEqual(previous(before: start.addingTimeInterval(86400 * 5)), "later")
        XCTAssertNil(previous(before: start, title: " "))
        XCTAssertNil(previous(before: start.addingTimeInterval(-21)))
    }

    func testAllDayStorageTravelsAcrossTimeZonesAndSurvivesTitleEdit() throws {
        let seoul = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let la = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let iso = ISO8601DateFormatter()
        var day = event("하루", 0, 1)
        day.allDay = true
        // March 8 is the spring-forward day in Los Angeles.
        day.start = try XCTUnwrap(iso.date(from: "2026-03-08T00:00:00+09:00"))
        day.end = try XCTUnwrap(iso.date(from: "2026-03-09T00:00:00+09:00"))
        let meeting = event("시간 지정", 0, 3600)
        try DayStore.save([day, meeting], to: file, timeZone: seoul)
        var local = try DayStore.load(from: file, timeZone: la)
        XCTAssertEqual(local[0].start, iso.date(from: "2026-03-08T00:00:00-08:00"))
        XCTAssertEqual(local[0].end, iso.date(from: "2026-03-09T00:00:00-07:00"))
        XCTAssertEqual(local[0].end.timeIntervalSince(local[0].start), 23 * 3600)
        XCTAssertEqual(local[1], meeting)
        local[0].title = "새 제목"
        try DayStore.save(local, to: file, timeZone: la)
        day.title = "새 제목"
        XCTAssertEqual(try DayStore.load(from: file, timeZone: seoul), [day, meeting])
    }

    func testVersionOneAllDayMigratesUsingCurrentCivilDateAndPreservesDuration() throws {
        struct Legacy: Encodable {
            var version = 1
            let events: [DayEvent]
        }
        let la = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let seoul = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let iso = ISO8601DateFormatter()
        var legacy = event("예전 일정", 0, 1)
        legacy.allDay = true
        legacy.start = try XCTUnwrap(iso.date(from: "2026-12-02T00:00:00+09:00"))
        legacy.end = try XCTUnwrap(iso.date(from: "2026-12-03T00:00:00+09:00"))
        let timed = event("저녁 약속", 0, 3600)
        try JSONEncoder().encode(Legacy(events: [legacy, timed])).write(to: file)
        XCTAssertEqual(try DayStore.load(from: file, timeZone: seoul), [legacy, timed])
        let migrated = try DayStore.load(from: file, timeZone: la)
        XCTAssertEqual(migrated[0].start, iso.date(from: "2026-12-01T00:00:00-08:00"))
        XCTAssertEqual(migrated[0].end, iso.date(from: "2026-12-02T00:00:00-08:00"))
        XCTAssertEqual(migrated[1], timed)
        try DayStore.save(migrated, to: file, timeZone: la)
        let returned = try DayStore.load(from: file, timeZone: seoul)
        XCTAssertEqual(returned[0].start, iso.date(from: "2026-12-01T00:00:00+09:00"))
        XCTAssertEqual(returned[1], timed)
    }

    func testImportConvertsTimedEventsToInstantsAndPreservesEditsOnRepeatedImport() throws {
        let original = event("existing", 20, 40)
        let backup = try exported([row("existing"), row("web"), row("web")])
        let merged = try DayStore.importing(backup, into: [original])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0], original)
        XCTAssertEqual(merged[1].start, ISO8601DateFormatter().date(from: "2026-12-02T00:00:00Z"))
        XCTAssertEqual(merged[1].end.timeIntervalSince(merged[1].start), 3600)
        XCTAssertEqual(merged[1].category, .project)
        XCTAssertFalse(merged[1].external)
        XCTAssertEqual(try DayStore.importing(backup, into: merged), merged)
    }

    func testAllDayImportKeepsCivilDatesAndExclusiveEnd() throws {
        var allDay = row("trip")
        allDay["allDay"] = true
        allDay["start"] = "2026-12-02T00:00"
        allDay["end"] = "2026-12-04T00:00"
        let imported = try XCTUnwrap(DayStore.importing(exported([allDay], zone: "Pacific/Honolulu"), into: []).first)
        let calendar = Calendar(identifier: .gregorian)
        XCTAssertEqual(calendar.component(.day, from: imported.start), 2)
        XCTAssertEqual(calendar.component(.day, from: imported.end), 4)
        XCTAssertEqual(calendar.startOfDay(for: imported.start), imported.start)
        XCTAssertNil(AgendaLogic.widgetEvents([imported], at: imported.end).next)
    }

    func testAllDayWebImportUsesFirstValidInstantWhenDstSkipsMidnight() throws {
        var value = row("공휴일")
        value["allDay"] = true
        value["start"] = "2018-11-04T00:00"
        value["end"] = "2018-11-05T00:00"
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        let result = try XCTUnwrap(DayStore.importing(exported([value]), into: [], timeZone: zone).first)
        let iso = ISO8601DateFormatter()
        XCTAssertEqual(result.start, iso.date(from: "2018-11-04T01:00:00-02:00"))
        XCTAssertEqual(result.end, iso.date(from: "2018-11-05T00:00:00-02:00"))
    }

    func testRepeatedDSTHourUsesFirstOccurrenceAsInTheBrowser() throws {
        var meeting = row("fall")
        meeting["start"] = "2026-11-01T01:30"
        meeting["end"] = "2026-11-01T02:30"
        let result = try XCTUnwrap(DayStore.importing(exported([meeting], zone: "America/Los_Angeles"), into: []).first)
        XCTAssertEqual(result.start, ISO8601DateFormatter().date(from: "2026-11-01T08:30:00Z"))
        XCTAssertEqual(result.end.timeIntervalSince(result.start), 7200)
    }

    func testInvalidImportRejectsWholeBatchIncludingConflictingAndReservedIDs() throws {
        let valid = row("valid")
        let invalidChanges: [[String: Any]] = [
            ["title": " "], ["start": "2026-02-30T08:00"], ["end": "2026-12-02T09:00"],
            ["start": "2026-12-02T9:00"], ["start": "2026-12-02T09:00Z"], ["category": "unknown"],
            ["allDay": true], ["id": "device:remote"], ["source": "google"], ["allDay": "false"],
        ]
        for changes in invalidChanges {
            let invalid = row("other").merging(changes) { _, new in new }
            XCTAssertThrowsError(try DayStore.importing(exported([valid, invalid]), into: []), "\(changes)")
        }
        XCTAssertThrowsError(try DayStore.importing(exported([valid, valid.merging(["title": "충돌"]) { _, new in new }]), into: []))
        XCTAssertThrowsError(try DayStore.importing(exported([valid], zone: "Wrong/Zone"), into: []))
        XCTAssertThrowsError(try DayStore.importing(exported([valid], version: 2), into: []))
        var gap = row("spring")
        gap["start"] = "2026-03-08T02:30"
        gap["end"] = "2026-03-08T04:00"
        XCTAssertThrowsError(try DayStore.importing(exported([gap], zone: "America/Los_Angeles"), into: []))
    }

    func testWidgetPrioritizesActiveTimedEventsAndBreaksTiesByID() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.startOfDay(for: now)
        let noon = start.addingTimeInterval(12 * 3600)
        func row(_ id: String, _ startHour: Int, _ endHour: Int, allDay: Bool = false) -> DayEvent {
            var item = event(id, 0, 0)
            item.start = start.addingTimeInterval(Double(startHour) * 3600)
            item.end = start.addingTimeInterval(Double(endHour) * 3600)
            item.allDay = allDay
            return item
        }
        let rows = [row("이후", 15, 16), row("종일", 0, 24, allDay: true),
                    row("b", 11, 14), row("끝남", 1, 12), row("a", 11, 14),
                    row("먼저 끝남", 12, 13), row("다음 날", 24, 25)]
        for input in [rows, Array(rows.reversed())] {
            let current = AgendaLogic.widgetEvents(input, at: noon, calendar: calendar)
            XCTAssertEqual(current.next?.id, "먼저 끝남")
            XCTAssertEqual(current.today.map(\.id), ["먼저 끝남", "a", "b"])
            let later = AgendaLogic.widgetEvents(input, at: start.addingTimeInterval(14 * 3600), calendar: calendar)
            XCTAssertEqual(later.today.map(\.id), ["종일", "이후"])
        }
    }

    func testWidgetWindowMovesAtLocalMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let midnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        let horizon = try XCTUnwrap(calendar.date(byAdding: .day, value: 30, to: day))
        var tomorrow = event("내일", 0, 0)
        tomorrow.start = midnight
        tomorrow.end = midnight.addingTimeInterval(600)
        var distant = tomorrow
        distant.id = "30일 경계"
        distant.start = horizon
        distant.end = horizon.addingTimeInterval(600)
        let before = AgendaLogic.widgetEvents([distant, tomorrow], at: day, calendar: calendar)
        XCTAssertEqual(before.next?.id, tomorrow.id)
        XCTAssertTrue(before.today.isEmpty)
        XCTAssertNil(AgendaLogic.widgetEvents([distant], at: day, calendar: calendar).next)
        let after = AgendaLogic.widgetEvents([tomorrow, distant], at: midnight, calendar: calendar)
        XCTAssertEqual(after.today.map(\.id), [tomorrow.id])
        XCTAssertEqual(AgendaLogic.widgetEvents([distant], at: midnight, calendar: calendar).next?.id, distant.id)
    }

    func testWidgetRefreshWaitsForPreparedEntriesUnlessExternalOrUnavailable() {
        let start = Calendar.current.startOfDay(for: now)
        let midnight = Calendar.current.dateInterval(of: .day, for: start)!.end
        let events = (1...70).map { index in
            var item = event("일정\(index)", 0, 0)
            item.start = start.addingTimeInterval(Double(index * 30))
            item.end = item.start.addingTimeInterval(10)
            return item
        }
        let capped = AgendaLogic.timelineDates(events, from: start).last!
        XCTAssertLessThan(capped, midnight)
        for end in [capped, midnight] {
            XCTAssertEqual(AgendaLogic.widgetReloadDate(now: start, lastEntry: end, hasSelectedCalendars: false, unavailable: false), end)
            XCTAssertEqual(AgendaLogic.widgetReloadDate(now: start, lastEntry: end, hasSelectedCalendars: true, unavailable: false),
                           min(end, start.addingTimeInterval(3600)))
        }
        XCTAssertEqual(AgendaLogic.widgetReloadDate(now: now, lastEntry: now, hasSelectedCalendars: true, unavailable: true),
                       now.addingTimeInterval(900))
    }

    func testTimelineContainsStartEndAndMidnightAndHasBoundedUniqueEntries() throws {
        let small = [event("meeting", 30, 80), event("next", 80, 150)]
        let values = AgendaLogic.timelineDates(small, from: now)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)))
        XCTAssertTrue(Set([now, now.addingTimeInterval(30), now.addingTimeInterval(80), now.addingTimeInterval(150), tomorrow]).isSubset(of: Set(values)))
        let many = (1...100).map { event("event-\($0)", Double($0 * 60), Double($0 * 60 + 20)) }
        let bounded = AgendaLogic.timelineDates(many, from: now)
        XCTAssertEqual(bounded.first, now)
        XCTAssertEqual(bounded.count, 48)
        XCTAssertEqual(bounded, Set(bounded).sorted())
    }

    func testEventDeletionNoticeNamesTheEventAndCountsTheRecordsThatStay() throws {
        var meeting = event("meeting", 0, 3_600)
        meeting.title = "주간 회의"
        meeting.start = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10)))
        let linked = meeting.deletionNotice(linkedRecords: 2)
        for part in ["2026년 12월 6일", "‘주간 회의’", "2개"] { XCTAssertTrue(linked.contains(part), linked) }
        XCTAssertFalse(meeting.deletionNotice(linkedRecords: 0).contains("기록"))

        meeting.title = String(repeating: "긴 제목 ", count: 30)
        let long = meeting.deletionNotice(linkedRecords: 2)
        XCTAssertTrue(long.contains("‘" + meeting.title.prefix(40) + "…’"), long)
        XCTAssertFalse(long.contains(meeting.title))
    }

    func testEventDeletionNoticeSaysThatTheWorkoutResultGoesToo() {
        var run = event("run", 0, 3_600)
        run.title = "달리기"
        run.category = .exercise
        run.workout = WorkoutRecord(goalMinutes: 30)
        XCTAssertFalse(run.deletionNotice(linkedRecords: 1).contains("운동 결과"))

        run.workout?.actualMinutes = 30
        XCTAssertTrue(run.deletionNotice(linkedRecords: 0).hasSuffix("운동 결과가 지워져요."))
        let linked = run.deletionNotice(linkedRecords: 1)
        XCTAssertTrue(linked.contains("운동 결과가 지워지고"), linked)
        XCTAssertTrue(linked.contains("기록 1개는 남아요"), linked)

        run.workout = nil
        run.checkIn = .rest
        XCTAssertTrue(run.deletionNotice(linkedRecords: 0).contains("운동 결과"))
    }
}
