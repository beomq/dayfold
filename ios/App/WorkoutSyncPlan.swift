import Foundation

struct HealthWorkoutSelection: Identifiable {
    let id: UUID
    let start: Date
    let end: Date
    let minutes: Int
    let metrics: HealthWorkoutMetrics

    func workoutRecord(linkingTo plan: WorkoutRecord? = nil) -> WorkoutRecord {
        WorkoutRecord(goalMinutes: plan?.goalMinutes, actualMinutes: minutes, healthWorkoutID: id.uuidString,
                      manualActivityName: plan?.manualActivityName, healthMetrics: metrics)
    }
}

enum WorkoutImportChoice: Hashable {
    case skip, create, link(String)
}

struct WorkoutSyncPlan {
    let samples: [HealthWorkoutSelection]
    let originals: [DayEvent]
    let calendar: Calendar

    let linkedIDs: Set<UUID>
    private let byDay: [Date: [DayEvent]]

    init(samples: [HealthWorkoutSelection], originals: [DayEvent], calendar: Calendar) {
        var seen = Set<UUID>()
        self.samples = samples.filter { seen.insert($0.id).inserted }
        self.originals = originals
        self.calendar = calendar
        linkedIDs = Set(originals.compactMap { $0.workout?.healthWorkoutID.flatMap(UUID.init(uuidString:)) })
        byDay = Dictionary(grouping: originals.filter {
            !$0.external && $0.category == .exercise && $0.workout?.healthWorkoutID == nil
        }) { calendar.startOfDay(for: $0.start) }
    }

    func candidates(for sample: HealthWorkoutSelection) -> [DayEvent] {
        (byDay[calendar.startOfDay(for: sample.start)] ?? []).sorted { abs($0.start.timeIntervalSince(sample.start)) < abs($1.start.timeIntervalSince(sample.start)) }
    }

    func defaultChoice(for sample: HealthWorkoutSelection) -> WorkoutImportChoice {
        linkedIDs.contains(sample.id) || !candidates(for: sample).isEmpty ? .skip : .create
    }

    // Existing workouts keep their planned times, notes, and goals when the user links a measurement.
    func applying(_ choices: [UUID: WorkoutImportChoice]) throws -> [DayEvent] {
        var events = originals
        for sample in samples where !linkedIDs.contains(sample.id) {
            switch choices[sample.id] ?? defaultChoice(for: sample) {
            case .skip: continue
            case .create:
                events.append(DayEvent(id: UUID().uuidString, title: sample.metrics.activityName,
                                       category: .exercise, start: sample.start, end: sample.end,
                                       allDay: false, location: "", notes: "", workout: sample.workoutRecord(), fromHealthImport: true))
            case let .link(id):
                guard candidates(for: sample).contains(where: { $0.id == id }),
                      let index = events.firstIndex(where: { $0.id == id }),
                      events[index].workout?.healthWorkoutID == nil else { throw LinkError.conflict }
                events[index].workout = sample.workoutRecord(linkingTo: events[index].workout)
                // A recorded workout supersedes a prior rest check on the selected appointment.
                if events[index].checkIn == .rest { events[index].checkIn = nil }
            }
        }
        return events
    }

    enum LinkError: LocalizedError {
        case conflict
        var errorDescription: String? { "한 일정에는 건강 운동 하나를 연결할 수 있어요. 연결할 일정을 다시 선택해 주세요." }
    }
}
