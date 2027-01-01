import EventKit
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

extension DeviceCalendars {
    /// What the settings row says about the connection. A saved choice alone does not mean it can be read now.
    static func connectionSummary(access: EKAuthorizationStatus, selected: Set<String>?, available: Set<String>) -> String {
        switch access {
        case .fullAccess:
            guard let selected else { return "확인할 수 없음" }
            guard !selected.isEmpty else { return "선택 안 함" }
            let missing = selected.subtracting(available).count
            return missing == 0 ? "\(selected.count)개 선택" : "\(selected.count)개 중 \(missing)개 확인 필요"
        case .denied: return "접근 꺼짐"
        case .restricted: return "기기에서 제한됨"
        default: return "연결 안 됨"
        }
    }

    /// Reads the current state away from the screen and without asking for permission.
    fileprivate static func currentConnection() async -> String {
        await Task.detached(priority: .userInitiated) {
            let access = EKEventStore.authorizationStatus(for: .event)
            let available = access == .fullAccess ? EKEventStore().calendars(for: .event).map(\.calendarIdentifier) : []
            return connectionSummary(access: access, selected: DayStore.defaults == nil ? nil : selectedIDs, available: Set(available))
        }.value
    }
}

struct DayfoldSettings: View {
    let onImport: (Data) throws -> Int
    let onCalendarChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var calendarStatus = ""
    @State private var calendarRevision = 0
    @State private var showImporter = false
    @State private var feedback: String?
    @State private var hideTitles = DayStore.defaults?.object(forKey: "hideLockTitles") as? Bool ?? true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        CalendarSelectionView {
                            onCalendarChange()
                            calendarRevision += 1
                        }
                    } label: {
                        LabeledContent { Text(calendarStatus) } label: {
                            Label("아이폰 캘린더 연결", systemImage: "calendar.badge.plus")
                        }
                    }
                    .accessibilityLabel("아이폰 캘린더 연결")
                    .accessibilityValue(calendarStatus)
                    Button { showImporter = true } label: {
                        Label("웹 일정 가져오기", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("캘린더")
                } footer: {
                    Text("웹 Dayfold의 ‘아이폰으로 내보내기’로 받은 파일(.json)을 선택하세요. 이미 가져온 일정은 한 번만 저장해요.")
                }

                Section("위젯") {
                    Toggle(isOn: Binding(get: { hideTitles }, set: setPrivacy)) {
                        Label("잠금 화면에서 제목 숨기기", systemImage: "lock")
                    }.accessibilityIdentifier("hideLockTitles")
                    NavigationLink {
                        WidgetHelp()
                    } label: {
                        Label("아이폰과 Mac에 위젯 추가", systemImage: "square.grid.2x2")
                    }
                }
                Section("지출") {
                    NavigationLink {
                        PaymentImportView()
                    } label: {
                        Label("결제 문자와 단축어", systemImage: "creditcard")
                    }
                    .accessibilityIdentifier("paymentShortcutSettings")
                }
                if let feedback {
                    Section { Text(feedback).accessibilityIdentifier("settingsFeedback") }
                }
            }
            .task(id: calendarRevision) {
                let latest = await DeviceCalendars.currentConnection()
                if !Task.isCancelled { calendarStatus = latest }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { calendarRevision += 1 }
            }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in calendarRevision += 1 }
            .navigationTitle("설정")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let count = try onImport(Data(contentsOf: url))
                    feedback = count == 0 ? "새로 가져올 일정이 없어요." : "일정 " + String(count) + "개를 가져왔어요."
                } catch let error as NSError {
                    if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError { return }
                    feedback = error.localizedDescription
                }
            }
        }
    }

    private func setPrivacy(_ value: Bool) {
        guard let defaults = DayStore.defaults else {
            feedback = "위젯 설정을 저장하지 못했어요. 앱을 완전히 닫았다가 다시 시도해 주세요."
            return
        }
        defaults.set(value, forKey: "hideLockTitles")
        hideTitles = value
        WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
    }
}

private struct WidgetHelp: View {
    private let quiet = Color.primary.opacity(0.76)

    private func place(_ name: String) -> some View { Text(name).foregroundStyle(quiet) }

    var body: some View {
        List {
            Section {
                Text("홈 화면의 빈 곳을 길게 누르고 위젯 추가에서 Dayfold를 찾으세요. 작은 위젯은 다음 일정, 중간 위젯은 오늘 남은 일정과 추가 버튼을 표시해요.")
            } header: { place("아이폰 홈 화면") }
            Section {
                Text("잠금 화면을 길게 눌러 사용자화한 뒤 시계 주변의 위젯 영역에서 Dayfold를 선택하세요.")
                Text("일정 제목은 처음에 숨겨져 있어요. 보이게 하려면 설정의 ‘잠금 화면에서 제목 숨기기’를 끄세요.")
            } header: { place("잠금 화면") }
            Section {
                Text("macOS Sonoma 14 이상에서 아이폰이 가까이 있거나 같은 Wi-Fi에 연결되어 있어야 해요. 일정 입력은 아이폰에서 할 수 있어요.")
                    .foregroundStyle(quiet)
                Text("같은 Apple 계정으로 로그인한 Mac에서 시스템 설정 → 데스크탑 및 Dock → 위젯 → iPhone 위젯 사용을 켜세요. 데스크탑을 보조 클릭하고 위젯 편집에서 Dayfold를 추가하세요.")
            } header: { place("Mac 데스크탑") }
        }
        .navigationTitle("위젯 추가")
        .navigationBarTitleDisplayMode(.inline)
    }
}
