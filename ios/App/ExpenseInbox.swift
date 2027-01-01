import EventKit
import SwiftUI

struct ExpenseInbox: View {
    let entries: [JournalEntry]
    let events: [DayEvent]
    var loadedCalendarWindow: DateInterval? = nil
    var localEventsLoaded = true
    let onSave: (JournalEntry, JournalEntry) throws -> Void
    let onOpen: (JournalEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var errorMessage: String?
    @State private var lookup: CalendarLookup?
    @State private var lookupSnapshot: DeviceCalendars.Snapshot?
    @State private var importing = false
    @State private var importedID: UUID?

    private struct CalendarLookup: Equatable {
        let entryID: UUID
        let paidAt: Date

        var window: DateInterval {
            PaymentMatching.calendarSearchWindow(around: paidAt)
        }
    }

    var body: some View {
        let calendar = Calendar.autoupdatingCurrent
        let byDay = Dictionary(grouping: entries.filter { $0.kind == .expense }) { entry in
            calendar.startOfDay(for: entry.day)
        }
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        Button { importing = true } label: {
                            Label("결제 문자 붙여넣기", systemImage: "doc.on.clipboard")
                                .frame(minHeight: 36)
                        }
                        .accessibilityIdentifier("expenseInboxImport")
                    }

                    if byDay.isEmpty {
                        // On its own, so that its clear background does not cut the corners of the row above.
                        Section {
                            ContentUnavailableView("아직 결제 내역이 없어요", systemImage: "creditcard",
                                                   description: Text("승인 문자를 붙여넣거나 생활 기록에서 지출을 추가하세요."))
                            .listRowBackground(Color.clear)
                        }
                        .listSectionSpacing(16)
                    } else {
                        ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                            Section {
                                ForEach((byDay[day] ?? []).sorted(by: latestFirst)) { entry in
                                    VStack(alignment: .leading, spacing: 4) {
                                        JournalEntryRow(entry: entry, onOpen: onOpen)
                                        if let payment = entry.payment, entry.eventID == nil, !payment.suggestionsDismissed {
                                            reviewOptions(entry, paidAt: payment.paidAt)
                                        }
                                    }
                                }
                            } header: {
                                Text(day.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).year().month().day().weekday()))
                            }
                        }
                    }
                }
                .sheet(isPresented: $importing, onDismiss: {
                    guard let id = importedID else { return }
                    importedID = nil
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }) {
                    NavigationStack {
                        PaymentImportView(onOpenPayment: { id in
                            importedID = id
                            importing = false
                        })
                    }
                }
            }
            .navigationTitle(RecordLibrary.payments.title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }.accessibilityIdentifier("expenseInboxClose")
                }
            }
        }
        .task(id: lookup) {
            guard let request = lookup else { return }
            let window = request.window
            let result = await Task.detached(priority: .userInitiated) {
                DeviceCalendars.snapshot(from: window.start, to: window.end)
            }.value
            guard !Task.isCancelled, lookup == request else { return }
            lookupSnapshot = result
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { clearLookup() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in clearLookup() }
        .alert("결제 기록을 변경하지 못했어요", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("확인") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func latestFirst(_ lhs: JournalEntry, _ rhs: JournalEntry) -> Bool {
        let left = lhs.payment?.paidAt ?? lhs.createdAt
        let right = rhs.payment?.paidAt ?? rhs.createdAt
        if left != right { return left > right }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    @ViewBuilder
    private func reviewOptions(_ entry: JournalEntry, paidAt: Date) -> some View {
        let request = CalendarLookup(entryID: entry.id, paidAt: paidAt)
        let hasDeviceCalendars = !DeviceCalendars.selectedIDs.isEmpty
        let hasAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        let currentLookup = hasDeviceCalendars && lookup == request
        let hasWindow = loadedCalendarWindow.map {
            $0.start <= request.window.start && $0.end >= request.window.end
        } ?? false
        let sources = if !hasDeviceCalendars {
            events.filter { !$0.external }
        } else if hasAccess && currentLookup, let lookupSnapshot, lookupSnapshot.isComplete {
            events.filter { !$0.external } + lookupSnapshot.events
        } else if hasWindow && hasAccess {
            events
        } else {
            [DayEvent]()
        }
        let candidates = localEventsLoaded ? PaymentMatching.candidates(for: entry, events: sources) : []
        if let first = candidates.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(candidates.count == 1 ? question(for: first, at: paidAt) : "이 결제를 어느 약속에 연결할까요?")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 18) {
                    if candidates.count == 1 {
                        Button { save(entry, event: first) } label: {
                            Text("연결하기").frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("expenseInboxLink-" + entry.id.uuidString)
                    } else {
                        Menu {
                            ForEach(candidates) { event in
                                Button(candidateTitle(event)) { save(entry, event: event) }
                            }
                        } label: {
                            Label("약속 선택", systemImage: "calendar")
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("expenseInboxChoose-" + entry.id.uuidString)
                    }
                    Button { save(entry, event: nil) } label: {
                        Text("건너뛰기").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("expenseInboxSkip-" + entry.id.uuidString)
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
        }
        if !localEventsLoaded || (hasDeviceCalendars && !hasAccess) {
            Text("일정을 모두 읽을 수 없어 약속 연결을 보류했어요.").font(.footnote).foregroundStyle(.secondary)
        } else if hasDeviceCalendars && !hasWindow {
            if currentLookup {
                if lookupSnapshot == nil {
                    ProgressView("결제 전후 30분 확인 중").font(.footnote)
                } else if lookupSnapshot?.isComplete == false {
                    Text("설정에서 연결된 캘린더를 확인해 주세요.").font(.footnote).foregroundStyle(.secondary)
                } else if candidates.isEmpty {
                    Text("결제 전후 30분 안에 약속이 없어요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Button {
                    lookupSnapshot = nil
                    lookup = request
                } label: {
                    Label("결제 전후 30분 약속 찾기", systemImage: "calendar.badge.clock")
                        .font(.footnote).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("expenseInboxLookup-" + entry.id.uuidString)
            }
        }
    }

    private func question(for event: DayEvent, at paidAt: Date) -> String {
        if paidAt < event.start {
            let minutes = Int(ceil(event.start.timeIntervalSince(paidAt) / 60))
            return "결제 " + String(minutes) + "분 뒤에 시작한 ‘" + event.title + "’에 연결할까요?"
        }
        if paidAt > event.end {
            let minutes = Int(ceil(paidAt.timeIntervalSince(event.end) / 60))
            return "결제 " + String(minutes) + "분 전에 끝난 ‘" + event.title + "’에 연결할까요?"
        }
        return "결제 시각의 ‘" + event.title + "’에 연결할까요?"
    }

    private func candidateTitle(_ event: DayEvent) -> String {
        let format = Date.FormatStyle.dateTime.locale(Locale(identifier: "ko_KR")).month().day().hour().minute()
        return event.title + " · " + event.start.formatted(format)
    }

    private func clearLookup() {
        lookup = nil
        lookupSnapshot = nil
    }

    private func save(_ entry: JournalEntry, event: DayEvent?) {
        var updated = entry
        updated.setPaymentEvent(event)
        do {
            try onSave(updated, entry)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
