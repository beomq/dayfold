import SwiftUI

struct WorkoutCalendarSync: View {
    let day: Date
    let events: [DayEvent]
    let onSave: ([DayEvent], [DayEvent]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var plan: WorkoutSyncPlan?
    @State private var choices: [UUID: WorkoutImportChoice] = [:]
    @State private var issue: String?
    @State private var attempt = 0

    private var interval: DateInterval {
        let calendar = agendaCalendar
        let last = min(day, Date())
        let lastDay = calendar.startOfDay(for: last)
        return DateInterval(start: calendar.date(byAdding: .day, value: -29, to: lastDay) ?? lastDay,
                            end: min(Date(), calendar.dateInterval(of: .day, for: last)?.end ?? Date()))
    }

    var body: some View {
        NavigationStack {
            List {
                if let issue {
                    Section {
                        Text(issue)
                        Button("다시 확인") { attempt += 1 }
                    }
                }
                if let plan {
                    let linked = plan.linkedIDs
                    let pending = plan.samples.filter { !linked.contains($0.id) }
                    let imported = plan.samples.count - pending.count
                    Section {
                        if !pending.isEmpty {
                            ForEach(pending) { sample in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(sample.metrics.activityName).font(.headline)
                                    Text(sample.start, format: .dateTime.locale(Locale(identifier: "ko_KR")).month().day().hour().minute())
                                    Text("\(sample.minutes)분").foregroundStyle(.secondary)
                                    Picker("저장 방법", selection: Binding(
                                        get: { choices[sample.id] ?? plan.defaultChoice(for: sample) },
                                        set: { choices[sample.id] = $0 }
                                    )) {
                                        Text("건너뛰기").tag(WorkoutImportChoice.skip)
                                        Text("새 운동으로 추가").tag(WorkoutImportChoice.create)
                                        ForEach(plan.candidates(for: sample)) { event in
                                            let time = event.start.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).hour().minute())
                                            Text("\(time) · \(event.title)에 연결").tag(WorkoutImportChoice.link(event.id))
                                        }
                                    }
                                    .pickerStyle(.menu)
                                }
                                .padding(.vertical, 4)
                            }
                        } else if imported == 0 {
                            Text("가져올 운동이 없어요. 건강 앱에서 이 기간의 운동과 Dayfold의 읽기 권한을 확인해 주세요.")
                        }
                        if imported > 0 { Label("이미 연결된 운동 \(imported)개", systemImage: "checkmark.circle") }
                    } header: {
                        Text(interval.start, format: .dateTime.month().day()) + Text(" – ") + Text(interval.end.addingTimeInterval(-1), format: .dateTime.month().day())
                    }
                } else if issue == nil {
                    ProgressView("최근 30일의 운동을 읽는 중")
                }
            }
            .navigationTitle("건강 운동 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let plan {
                        let available = plan.samples.filter { !plan.linkedIDs.contains($0.id) && (choices[$0.id] ?? plan.defaultChoice(for: $0)) != .skip }
                        Button("저장 \(available.count)건") {
                            do {
                                try onSave(plan.applying(choices), plan.originals)
                                dismiss()
                            } catch { issue = error.localizedDescription }
                        }
                        .disabled(available.isEmpty)
                    }
                }
            }
            .task(id: attempt) {
                issue = nil
                plan = nil
                choices = [:]
                do {
                    let samples = try await HealthWorkoutSelection.load(in: interval)
                    try Task.checkCancellation()
                    plan = WorkoutSyncPlan(samples: samples, originals: events, calendar: agendaCalendar)
                } catch {
                    if !Task.isCancelled { issue = error.localizedDescription }
                }
            }
        }
    }
}
