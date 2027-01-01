import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

struct DayfoldSettings: View {
    let onImport: (Data) throws -> Int
    let onCalendarChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var feedback: String?
    @State private var hideTitles = DayStore.defaults?.object(forKey: "hideLockTitles") as? Bool ?? true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        CalendarSelectionView(onChange: onCalendarChange)
                    } label: {
                        Label("아이폰 캘린더 연결", systemImage: "calendar.badge.plus")
                    }
                    Button { showImporter = true } label: {
                        Label("웹 일정 가져오기", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("캘린더")
                } footer: {
                    Text("웹 Dayfold의 ‘아이폰으로 내보내기’로 받은 파일(.json)을 선택하세요. 이미 가져온 일정은 한 번만 저장합니다.")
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
            .navigationTitle("설정")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let count = try onImport(Data(contentsOf: url))
                    feedback = count == 0 ? "새로 가져올 일정이 없습니다." : "일정 " + String(count) + "개를 가져왔습니다."
                } catch let error as NSError {
                    if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError { return }
                    feedback = error.localizedDescription
                }
            }
        }
    }

    private func setPrivacy(_ value: Bool) {
        guard let defaults = DayStore.defaults else {
            feedback = "위젯 설정을 저장하지 못했습니다. 앱을 완전히 닫았다가 다시 시도해 주세요."
            return
        }
        defaults.set(value, forKey: "hideLockTitles")
        hideTitles = value
        WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
    }
}

private struct WidgetHelp: View {
    var body: some View {
        List {
            Section("아이폰 홈 화면") {
                Text("홈 화면의 빈 곳을 길게 누르고 위젯 추가에서 Dayfold를 찾으세요. 작은 위젯은 다음 일정, 중간 위젯은 오늘 남은 일정과 추가 버튼을 표시합니다.")
            }
            Section("잠금 화면") {
                Text("잠금 화면을 길게 눌러 사용자화한 뒤 시계 주변의 위젯 영역에서 Dayfold를 선택하세요.")
            }
            Section("Mac 데스크탑") {
                Text("같은 Apple 계정으로 로그인한 Mac에서 시스템 설정 → 데스크탑 및 Dock → 위젯 → iPhone 위젯 사용을 켜세요. 데스크탑을 보조 클릭하고 위젯 편집에서 Dayfold를 추가하세요.")
                Text("macOS Sonoma 14 이상에서 아이폰이 가까이 있거나 같은 Wi-Fi에 연결되어 있어야 합니다. 일정 입력은 아이폰에서 할 수 있습니다.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("위젯 추가")
        .navigationBarTitleDisplayMode(.inline)
    }
}
