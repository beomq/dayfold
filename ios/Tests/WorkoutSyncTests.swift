import XCTest
@testable import Dayfold

final class WorkoutSyncTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_780_000_000)
    private func sample() -> HealthWorkoutSelection {
        HealthWorkoutSelection(id: UUID(), start: start, end: start.addingTimeInterval(1800), minutes: 30,
                               metrics: HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 1800, distanceMeters: 4800))
    }

    func testRepeatedImportKeepsOneProtectedWorkout() throws {
        let run = sample()
        let plan = WorkoutSyncPlan(samples: [run, run], originals: [], calendar: .current)
        let events = try plan.applying([:])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.fromHealthImport, true)
        XCTAssertEqual(events.first?.workout?.healthMetrics?.distanceMeters, 4800)
        let second = WorkoutSyncPlan(samples: [run], originals: events, calendar: .current)
        XCTAssertEqual(try second.applying([run.id: .create]), events)
    }

    func testManualWorkoutRequiresChoiceAndKeepsItsIdentityAndGoal() throws {
        let run = sample()
        let event = DayEvent(id: "original", title: "퇴근 후 달리기", category: .exercise, start: start,
                             end: start.addingTimeInterval(1500), allDay: false, location: "", notes: "공원",
                             workout: WorkoutRecord(goalMinutes: 25))
        let other = sample()
        let plan = WorkoutSyncPlan(samples: [run, other], originals: [event], calendar: .current)
        XCTAssertEqual(try plan.applying([:]), [event])
        let rows = try plan.applying([run.id: .link(event.id)])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].id, event.id)
        XCTAssertEqual(rows[0].notes, "공원")
        XCTAssertEqual(rows[0].workout?.goalMinutes, 25)
        XCTAssertEqual(rows[0].workout?.actualMinutes, 30)
        XCTAssertThrowsError(try plan.applying([run.id: .link(event.id), other.id: .link(event.id)]))
    }

    func testLinkingKeepsManualActivityWhenOnlyTheCalendarIsRestored() throws {
        let run = sample()
        let event = DayEvent(id: "walk", title: "아침 운동", category: .exercise, start: start, end: run.end,
                             allDay: false, location: "", notes: "", workout: WorkoutRecord(manualActivityName: "걷기"))
        let plan = WorkoutSyncPlan(samples: [run], originals: [event], calendar: .current)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("calendar.json")

        try DayStore.save(plan.applying([run.id: .link(event.id)]), to: url)

        XCTAssertEqual(try DayStore.load(from: url).first?.workout?.activityName, "달리기")
        XCTAssertEqual(try DayStore.load(from: url, includingLinkedWorkouts: false), [event])
    }
}
