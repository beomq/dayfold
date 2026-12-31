import EventKit
import SwiftUI
import UIKit

struct CalendarSelectionView: View {
    let onChange: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var store = EKEventStore()
    @State private var status = EKEventStore.authorizationStatus(for: .event)
    @State private var calendars: [EKCalendar] = []
    @State private var selected: Set<String> = []
    @State private var requesting = false
    @State private var errorMessage: String?

    private var sources: [EKSource] {
        var seen = Set<String>()
        return calendars.compactMap { $0.source }.filter { seen.insert($0.sourceIdentifier).inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var unreachable: Set<String> {
        DeviceCalendars.unreachable(selected, found: status == .fullAccess ? Set(calendars.map(\.calendarIdentifier)) : nil)
    }

    var body: some View {
        List {
            if status == .fullAccess {
                unreachableSection("찾을 수 없는 캘린더 \(unreachable.count)개", action: "선택에서 빼기",
                                   note: "아이폰에서 지웠거나 계정 연결이 끊긴 캘린더예요. 빼도 아이폰의 캘린더는 그대로 있어요. 다시 나타나면 새로 골라 주세요.")
                if calendars.isEmpty {
                    Section {
                        ContentUnavailableView("표시할 캘린더가 없어요", systemImage: "calendar",
                                               description: Text("iPhone에 캘린더 계정을 추가하면 여기에 나타나요."))
                    }
                } else {
                    Section {
                        Label("앱과 위젯에 표시할 캘린더를 선택하세요.", systemImage: "checklist")
                            .font(.subheadline)
                    }
                    ForEach(sources, id: \.sourceIdentifier) { source in
                        Section(source.title) {
                            ForEach(calendars.filter { $0.source?.sourceIdentifier == source.sourceIdentifier },
                                    id: \.calendarIdentifier) { calendar in
                                Toggle(isOn: selection(for: calendar.calendarIdentifier)) {
                                    HStack {
                                        Circle().fill(Color(cgColor: calendar.cgColor ?? UIColor.systemGray.cgColor))
                                            .frame(width: 10, height: 10)
                                        Text(calendar.title)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Section {
                    switch status {
                    case .denied:
                        Button("설정에서 캘린더 접근 허용", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    case .restricted:
                        Label("기기 제한으로 캘린더에 접근할 수 없어요.", systemImage: "lock")
                    default:
                        Button {
                            Task { await requestPermission() }
                        } label: {
                            Label(requesting ? "권한 확인 중…" : "iPhone 캘린더 연결", systemImage: "calendar.badge.plus")
                        }
                        .disabled(requesting)
                    }
                } header: {
                    Text("캘린더 접근")
                } footer: {
                    Text("기존 일정을 읽으려면 iOS 권한 창에서 ‘전체 접근’을 허용해야 해요. Dayfold는 선택한 캘린더의 일정을 읽기만 해요.")
                }
                unreachableSection("선택해 둔 캘린더 \(unreachable.count)개", action: "캘린더 연결 끝내기",
                                   note: "접근을 허용하지 않아 읽지 못하고 있어요. 연결을 끝내면 Dayfold에 저장한 일정만 표시하고, 아이폰의 캘린더는 그대로 있어요.")
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            Section("Google 캘린더 연결 방법") {
                Text(googleInstructions)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("연결할 캘린더")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)) { _ in
            refresh()
        }
    }

    private var googleInstructions: String {
        if #available(iOS 18, *) {
            return "iPhone 설정 → 앱 → 캘린더 → 캘린더 계정에서 Google 계정을 추가하고 ‘캘린더’를 켜세요. 이 화면으로 돌아와 표시할 캘린더를 선택하세요."
        }
        return "iPhone 설정 → 캘린더 → 계정에서 Google 계정을 추가하고 ‘캘린더’를 켜세요. 이 화면으로 돌아와 표시할 캘린더를 선택하세요."
    }

    // Nothing is removed by itself: an account can come back.
    @ViewBuilder private func unreachableSection(_ title: String, action: String, note: String) -> some View {
        if !unreachable.isEmpty {
            Section {
                Label(title, systemImage: "calendar.badge.exclamationmark")
                Button(action) { save(selected.subtracting(unreachable)) }
                    .accessibilityIdentifier("removeUnreachableCalendars")
            } footer: {
                Text(note)
            }
        }
    }

    private func selection(for identifier: String) -> Binding<Bool> {
        Binding {
            selected.contains(identifier)
        } set: { isEnabled in
            var updated = selected
            if isEnabled { updated.insert(identifier) } else { updated.remove(identifier) }
            save(updated)
        }
    }

    private func save(_ updated: Set<String>) {
        guard DeviceCalendars.saveSelection(updated) else {
            errorMessage = "캘린더 선택을 저장하지 못했어요. 앱의 공유 저장소 설정을 확인해 주세요."
            return
        }
        errorMessage = nil
        selected = updated
        onChange()
    }

    private func refresh() {
        let previous = status
        status = EKEventStore.authorizationStatus(for: .event)
        selected = DeviceCalendars.selectedIDs
        calendars = status == .fullAccess
            ? store.calendars(for: .event).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : []
        if previous != status { onChange() }
    }

    @MainActor
    private func requestPermission() async {
        requesting = true
        defer { requesting = false }
        do {
            _ = try await store.requestFullAccessToEvents()
            errorMessage = nil
        } catch {
            errorMessage = "캘린더 접근을 요청하지 못했어요. iPhone 설정에서 Dayfold의 캘린더 권한을 확인해 주세요."
        }
        refresh()
    }
}
