import SwiftUI

enum WorkoutArchiveScope: String, CaseIterable, Identifiable {
    case recorded = "기록"
    case plans = "계획"

    var id: Self { self }

    func matches(in events: [DayEvent], query: String) -> [DayEvent] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return events.filter { event in
            guard event.category == .exercise, !event.external else { return false }
            let hasResult = event.checkIn != nil || event.workout?.actualMinutes != nil
            guard hasResult == (self == .recorded) else { return false }
            return words.allSatisfy { word in
                [event.title, event.location, event.notes].contains { $0.localizedCaseInsensitiveContains(String(word)) }
            }
        }.sorted { ($0.start, $0.id) > ($1.start, $1.id) }
    }
}

struct WorkoutArchive: View {
    let events: [DayEvent]
    let onAdd: () -> Void
    let onOpen: (DayEvent) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scope = WorkoutArchiveScope.recorded
    @State private var query = ""

    var body: some View {
        let results = scope.matches(in: events, query: query)
        let calendar = agendaCalendar
        let days = Dictionary(grouping: results) { calendar.startOfDay(for: $0.start) }
        NavigationStack {
            List {
                Picker("운동 목록", selection: $scope) {
                    ForEach(WorkoutArchiveScope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("workoutArchiveScope")

                if days.isEmpty {
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView("검색된 운동이 없어요", systemImage: "magnifyingglass")
                    } else if scope == .recorded {
                        ContentUnavailableView("아직 운동 기록이 없어요", systemImage: "figure.run",
                                               description: Text("＋로 운동을 기록하거나 계획에서 운동 결과를 남겨 보세요."))
                    } else {
                        ContentUnavailableView("결과를 기다리는 운동이 없어요", systemImage: "calendar")
                    }
                }
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section {
                        ForEach(days[day] ?? []) { event in workoutRow(event) }
                    } header: {
                        Text(day, format: .dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday())
                    }
                }
            }
            .accessibilityIdentifier("workoutArchiveList")
            .navigationTitle("운동 기록")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "운동 이름, 장소, 메모 검색")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onAdd) { Label("추가", systemImage: "plus") }
                        .accessibilityLabel("운동 기록 추가")
                        .accessibilityIdentifier("workoutArchiveAdd")
                }
            }
        }
    }

    private func workoutRow(_ event: DayEvent) -> some View {
        Button { onOpen(event) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(event.title).font(.headline)
                    Text(metrics(for: event)).font(.subheadline).foregroundStyle(.secondary)
                    if let checkIn = event.checkIn {
                        Label(checkIn.label, systemImage: checkIn.symbol)
                            .font(.subheadline).foregroundStyle(EventCategory.exercise.tint)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workoutArchiveRow-" + event.id)
        .privacySensitive()
    }

    private func metrics(for event: DayEvent) -> String {
        let time = event.allDay ? "종일" :
            event.start.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).hour().minute())
        let actual = event.workout?.actualMinutes.map { "실제 " + String($0) + "분" }
        let goal = event.workout?.goalMinutes.map { "목표 " + String($0) + "분" }
        return [time, actual, goal].compactMap { $0 }.joined(separator: " · ")
    }
}
