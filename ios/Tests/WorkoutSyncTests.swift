import HealthKit
import XCTest
@testable import Dayfold

/// Holds an answer back, as Health can, even after the caller stopped waiting.
private final class HeldAnswer: @unchecked Sendable {
    var reply: CheckedContinuation<Int, Never>?
}

final class WorkoutSyncTests: XCTestCase {
    func testHealthWaitEndsWithoutAnAnswerAndIgnoresALateOne() async {
        let held = HeldAnswer()
        let asked = expectation(description: "asked"), late = expectation(description: "late answer")
        var outcomes: [Result<Int, WorkoutImportError>] = []
        // The first try ends by itself. Its answer arrives only after the second try has its own.
        do {
            let answer = try await healthAnswer(within: .milliseconds(200)) { () async -> Int in
                let answer = await withCheckedContinuation { (reply: CheckedContinuation<Int, Never>) in
                    held.reply = reply
                    asked.fulfill()
                }
                late.fulfill()
                return answer
            }
            outcomes.append(.success(answer))
        } catch {
            outcomes.append(.failure(WorkoutImportError(error)))
        }
        do {
            outcomes.append(.success(try await healthAnswer { 2 }))
        } catch {
            outcomes.append(.failure(WorkoutImportError(error)))
        }
        await fulfillment(of: [asked], timeout: 5)
        held.reply?.resume(returning: 1)
        await fulfillment(of: [late], timeout: 5)
        XCTAssertEqual(outcomes, [.failure(.noAnswer), .success(2)])
    }

    func testClosingEndsTheHealthWaitEvenIfHealthKeepsWorking() async {
        let held = HeldAnswer()
        let asked = expectation(description: "asked")
        let waiting = Task {
            // Without a limit, as while the permission sheet is open.
            try await healthAnswer(within: nil) {
                await withCheckedContinuation { (reply: CheckedContinuation<Int, Never>) in
                    held.reply = reply
                    asked.fulfill()
                }
            }
        }
        await fulfillment(of: [asked], timeout: 5)
        waiting.cancel()
        do {
            _ = try await waiting.value
            XCTFail("닫은 뒤에는 결과를 돌려주면 안 된다")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        held.reply?.resume(returning: 1)
    }

    func testHealthAnswersPassThroughAndOnlyAConfirmedLockAsksToUnlock() async throws {
        let answer = try await healthAnswer { 7 }
        XCTAssertEqual(answer, 7)
        let locked = WorkoutImportError(HKError(.errorDatabaseInaccessible))
        XCTAssertEqual(locked, .locked)
        XCTAssertEqual(WorkoutImportError(HKError(.errorInvalidArgument)), .failed)
        XCTAssertEqual(WorkoutImportError(CocoaError(.featureUnsupported)), .failed)
        XCTAssertTrue(locked.message.contains("잠금"))
        for other in [WorkoutImportError.failed, .noAnswer, .unavailable] { XCTAssertFalse(other.message.contains("잠금")) }
    }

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
