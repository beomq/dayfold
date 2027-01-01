import HealthKit
import SwiftUI

struct WorkoutImportView: View {
    let day: Date
    let onSelect: (HealthWorkoutSelection) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading
    @State private var attempt = 0
    @State private var waitsLong = false

    private enum Phase {
        case loading, unavailable
        case failed(WorkoutImportError)
        case loaded([HealthWorkoutSelection])
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch phase {
                    case .loading:
                        ProgressView("운동 기록 불러오는 중")
                        if waitsLong {
                            Text("답을 기다리고 있어요. 기다리지 않고 직접 입력해도 돼요.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    case .unavailable:
                        Text("이 기기에서는 건강 앱 운동 기록을 읽을 수 없어요.")
                    case .failed(let error):
                        Text(error.message)
                        Button("다시 시도") { attempt += 1 }
                    case .loaded(let choices):
                        if choices.isEmpty {
                            Text("이날 가져올 수 있는 운동이 없어요. 건강 앱에서 운동 날짜와 Dayfold의 읽기 권한을 확인해 주세요.")
                            Button("다시 확인") { attempt += 1 }
                        }
                        ForEach(choices) { workout in
                            Button {
                                onSelect(workout)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(workout.metrics.activityName)
                                            .font(.headline)
                                        Text(workout.start, style: .time)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(workout.minutes)분")
                                        .monospacedDigit()
                                        .foregroundStyle(.teal)
                                }
                                .foregroundStyle(.primary)
                                .padding(.vertical, 3)
                            }
                        }
                    }
                } header: {
                    Text(day, format: .dateTime.year().month().day().weekday())
                }
                Section {
                    Button("직접 입력하기") { dismiss() }
                }
            }
            .navigationTitle("건강 앱 운동")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .task(id: attempt) { await loadWorkouts() }
            .task(id: attempt) {
                waitsLong = false
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { waitsLong = true }
            }
        }
    }

    @MainActor
    private func loadWorkouts() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            phase = .unavailable
            return
        }
        guard let interval = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: day) else {
            phase = .failed(.failed)
            return
        }
        phase = .loading
        do {
            let choices = try await HealthWorkoutSelection.load(in: interval)
            try Task.checkCancellation()
            phase = .loaded(choices)
        } catch {
            if !Task.isCancelled { phase = .failed(WorkoutImportError(error)) }
        }
    }
}

extension HealthWorkoutSelection {
    private static let energy = HKQuantityType(.activeEnergyBurned)
    private static let heartRate = HKQuantityType(.heartRate)
    private static let distances: [HKQuantityType] = {
        var types: [HKQuantityType] = [.init(.distanceWalkingRunning), .init(.distanceCycling), .init(.distanceSwimming),
                                       .init(.distanceWheelchair), .init(.distanceDownhillSnowSports)]
        if #available(iOS 18, *) {
            types += [.init(.distanceRowing), .init(.distancePaddleSports), .init(.distanceSkatingSports),
                      .init(.distanceCrossCountrySkiing)]
        }
        return types
    }()

    static func load(in interval: DateInterval) async throws -> [Self] {
        guard HKHealthStore.isHealthDataAvailable() else { throw WorkoutImportError.unavailable }
        let store = HKHealthStore()
        let readTypes = Set<HKObjectType>(distances).union([HKObjectType.workoutType(), energy, heartRate])
        do {
            let access = try await healthAnswer {
                return try await store.statusForAuthorizationRequest(toShare: [], read: readTypes)
            }
            if access != .unnecessary {
                // The permission sheet waits for the person, so reading it has no time limit.
                _ = try await healthAnswer(within: nil) {
                    try await store.requestAuthorization(toShare: [], read: readTypes)
                    return true
                }
            }
            return try await healthAnswer {
                let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: .strictStartDate)
                let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)],
                                                    sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
                let samples = try await query.result(for: store)
                return samples.filter { $0.startDate < interval.end }.compactMap { HealthWorkoutSelection($0) }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw WorkoutImportError(error)
        }
    }
}

/// Health may never answer and may ignore cancellation. This stops waiting without it and drops a late answer.
/// Without a limit it still stops when the caller is cancelled.
func healthAnswer<Answer: Sendable>(within limit: Duration? = .seconds(30),
                                    _ ask: @escaping @Sendable () async throws -> Answer) async throws -> Answer {
    let (answers, continuation) = AsyncThrowingStream<Answer, Error>.makeStream()
    let asking = Task {
        do {
            continuation.yield(try await ask())
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }
    let timer = Task {
        guard let limit else { return }
        try await Task.sleep(for: limit)
        continuation.finish(throwing: WorkoutImportError.noAnswer)
    }
    defer {
        asking.cancel()
        timer.cancel()
    }
    for try await answer in answers { return answer }
    throw CancellationError()
}

extension HealthWorkoutSelection {
    init?(_ sample: HKWorkout) {
        guard sample.endDate > sample.startDate else { return nil }
        let measuredDistances = Self.distances.compactMap {
            sample.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter())
        }
        let energy = sample.statistics(for: Self.energy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let heart = sample.statistics(for: Self.heartRate)?.averageQuantity()?.doubleValue(for: bpm)
        // Workout duration excludes pauses; elapsed wall-clock time includes them.
        let measured = HealthWorkoutMetrics(activityName: Self.activityName(sample.workoutActivityType),
                                           durationSeconds: sample.duration, kilocalories: energy,
                                           distanceMeters: measuredDistances.isEmpty ? nil : measuredDistances.reduce(0, +),
                                           averageHeartRate: heart)
        guard measured.isValid, let minutes = measured.minutes else { return nil }
        id = sample.uuid
        start = sample.startDate
        end = sample.endDate
        self.minutes = minutes
        metrics = measured
    }

    private static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "달리기"
        case .walking: "걷기"
        case .wheelchairWalkPace: "휠체어 걷기"
        case .wheelchairRunPace: "휠체어 달리기"
        case .cycling: "자전거"
        case .hiking: "등산"
        case .swimming: "수영"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "근력 운동"
        case .yoga: "요가"
        case .pilates: "필라테스"
        case .highIntensityIntervalTraining: "고강도 인터벌 트레이닝"
        case .coreTraining: "코어 운동"
        case .soccer: "축구"
        case .basketball: "농구"
        case .tennis: "테니스"
        case .rowing: "조정"
        case .paddleSports: "패들 스포츠"
        case .downhillSkiing, .crossCountrySkiing: "스키"
        case .snowboarding: "스노보드"
        case .skatingSports: "스케이팅"
        default: "기타 운동"
        }
    }
}

enum WorkoutImportError: LocalizedError {
    case unavailable, locked, noAnswer, failed

    init(_ error: Error) {
        if let known = error as? WorkoutImportError {
            self = known
        } else if let health = error as? HKError, health.code == .errorDatabaseInaccessible {
            self = .locked
        } else {
            self = .failed
        }
    }

    /// Only a confirmed lock asks to unlock the device.
    var message: String {
        switch self {
        case .unavailable: "이 기기에서는 건강 앱 운동 기록을 읽을 수 없어요."
        case .locked: "이 기기의 잠금을 풀고 다시 시도해 주세요."
        case .noAnswer: "30초 안에 답을 받지 못해 기다리기를 멈췄어요. 다시 시도해 주세요."
        case .failed: "운동 기록을 가져오지 못했어요. 다시 시도해 주세요."
        }
    }

    var errorDescription: String? { message }
}
