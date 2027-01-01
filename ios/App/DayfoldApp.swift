import EventKit
import SwiftUI
import WidgetKit

@main
struct DayfoldApp: App {
    @UIApplicationDelegateAdaptor(DayfoldAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            DayfoldHome()
                .tint(.dayfoldAccent)
        }
    }
}

private final class DayfoldAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        WorkoutNotifications.shared.register()
        return true
    }
}

private enum CalendarRole: String, CaseIterable, Identifiable {
    case all, workout, activity, reading, expense

    var id: Self { self }
    var title: String { menuTitle + " 캘린더" }
    var menuTitle: String {
        switch self {
        case .all: "전체"
        case .workout: "운동"
        case .activity: "활동"
        case .reading: "독서"
        case .expense: "지출"
        }
    }
    var symbol: String {
        switch self {
        case .all: "calendar"
        case .workout: "figure.run"
        case .activity: "checklist"
        case .reading: "book"
        case .expense: "creditcard"
        }
    }
    var screenID: String {
        switch self {
        case .all: "roleAllCalendar"
        case .workout: "roleWorkoutCalendar"
        case .activity: "roleActivityCalendar"
        case .reading: "roleReadingCalendar"
        case .expense: "roleExpenseCalendar"
        }
    }
}

private struct CalendarRoleMenu: View {
    let selected: CalendarRole
    let onSelect: (CalendarRole) -> Void

    @State private var isOpen = false
    @State private var requestedRole: CalendarRole?
    @AccessibilityFocusState private var focusedRole: CalendarRole?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 8) {
                Image(systemName: selected.symbol).foregroundStyle(Color.dayfoldAccent)
                Text(selected.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("캘린더 선택")
        .accessibilityValue(selected.title)
        .accessibilityIdentifier("roleCalendarPicker")
        .popover(isPresented: $isOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            ViewThatFits(in: .vertical) {
                options.fixedSize(horizontal: false, vertical: true)
                ScrollView { options }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: typeSize.isAccessibilitySize ? 250 : 200)
            .presentationCompactAdaptation(.popover)
            .onAppear { focusedRole = selected }
            .onDisappear {
                // Let the popover close before navigation can present the unsaved-draft alert.
                if let requestedRole {
                    self.requestedRole = nil
                    onSelect(requestedRole)
                }
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(CalendarRole.allCases) { role in
                Button {
                    requestedRole = role == selected ? nil : role
                    isOpen = false
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: role.symbol)
                            .foregroundStyle(Color.dayfoldAccent)
                            .frame(width: iconWidth)
                        Text(role.menuTitle)
                        Spacer(minLength: 6)
                        if role == selected {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.dayfoldAccent)
                        }
                    }
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(role.menuTitle)
                .accessibilityAddTraits(role == selected ? .isSelected : [])
                .accessibilityFocused($focusedRole, equals: role)
                .accessibilityIdentifier("roleCalendar-" + role.rawValue)
            }
        }
        .padding(8)
    }
}

private enum HomeSheet: Identifiable, Equatable {
    case search
    case settings
    case library(RecordLibrary)
    case libraryIndex
    case agendaFilter
    case workoutSync
    case routineManager
    case lesson(UUID)
    case readingCheck(DayRoutine, Date)

    var id: String {
        switch self {
        case .search: return "search"
        case .settings: return "settings"
        case let .library(library): return "library/" + library.rawValue
        case .libraryIndex: return "library/index"
        case .workoutSync: return "workout/sync"
        case .agendaFilter: return "calendar/filter"
        case .routineManager: return "routines"
        case let .lesson(id): return "lesson/" + id.uuidString
        case let .readingCheck(routine, day): return "check/\(routine.id)/\(DayRoutine.dayKey(day))"
        }
    }
}

private struct ArchiveDraft: Identifiable {
    let entry: JournalEntry
    let existing: Bool
    var id: UUID { entry.id }
}

private enum WorkoutSelection: Identifiable {
    case record
    case edit(DayEvent)

    var id: String {
        switch self {
        case .record: "new-workout"
        case let .edit(event): "edit-" + event.id
        }
    }
}

private enum EditorDestination: Identifiable {
    case add(Date, end: Date? = nil, place: SavedPlace? = nil)
    case edit(DayEvent)
    case workout(Date, planned: Bool)
    case quickRecord(Date)
    case journal(JournalEntry, existing: Bool, returnTo: DayEvent?)
    case routine(DayRoutine, existing: Bool)

    var id: String {
        switch self {
        case let .add(start, end, place): return "add/\(start.timeIntervalSince1970)/\(end?.description ?? "")/\(place?.id.uuidString ?? "")"
        case let .edit(event): return "edit/" + event.id
        case let .workout(day, planned): return "workout/\(day.timeIntervalSince1970)/\(planned)"
        case let .quickRecord(now): return "record/\(now.timeIntervalSince1970)"
        case let .journal(entry, _, _): return "journal/\(entry.id)"
        case let .routine(routine, _): return "routine/\(routine.id)"
        }
    }
}

private enum HomeAction {
    case editor(EditorDestination, selectStartDay: Bool = false)
    case selectDay(Date)
    case selectCalendar(CalendarRole, Date?)
    case showDay(Date)
    case today
}

struct CalendarQuery: Equatable {
    let startOfMonth: Date
    let revision: Int

    /// Reading the same month and calendars again, as after coming back, keeps the last result until the new one is there.
    func canShow(_ loaded: CalendarQuery?, readFor readIDs: Set<String>?, selectedIDs: Set<String>) -> Bool {
        guard let loaded else { return false }
        return loaded == self || loaded.startOfMonth == startOfMonth && readIDs == selectedIDs
    }

    var window: DateInterval? {
        let cal = Calendar.current
        guard let start = cal.date(byAdding: .month, value: -1, to: startOfMonth),
              let end = cal.date(byAdding: .month, value: 2, to: startOfMonth) else { return nil }
        return DateInterval(start: start, end: end)
    }
}

struct HomeRefreshState {
    enum LocalSource: String, CaseIterable {
        case events = "일정"
        case journal = "생활 기록"
    }

    enum ReadFailure { case unreadable, newerFormat }

    /// What the home says about the files it could not read, and which of them are worth another try.
    struct ReadNotice: Equatable {
        let title: String
        let details: [String]
        let retries: [LocalSource]
    }

    // No result yet, a failed read, and a successful empty read are different.
    private enum ReadResult: Equatable { case loaded, failed(ReadFailure) }
    private var reads: [LocalSource: ReadResult] = [:]
    private(set) var showsReadAlert = false
    var localEvents: [DayEvent] = []
    var journalEntries: [JournalEntry] = []
    var routineState = RoutineState()
    private(set) var lessonPasses: [LessonPass] = []

    var failedSources: [LocalSource] { LocalSource.allCases.filter { failure(of: $0) != nil } }
    var localEventsLoaded: Bool { reads[.events] == .loaded }
    var journalLoaded: Bool { reads[.journal] == .loaded }

    mutating func dismissReadAlert() {
        showsReadAlert = false
    }

    var hasJournalRows: Bool { !journalEntries.isEmpty || !routineState.routines.isEmpty || !lessonPasses.isEmpty }

    func hasEvents(in period: DateInterval, hiding hidden: Set<EventCategory> = []) -> Bool {
        localEvents.contains { $0.start < period.end && $0.end > period.start && !hidden.contains($0.category) }
    }

    /// Whether anything is known about workouts, now or from an earlier read. Otherwise a count would be made up.
    var knowsWorkouts: Bool { localEventsLoaded || localEvents.contains { $0.category == .exercise } }

    enum OpenedEvent: Equatable { case found(DayEvent), gone, unread }

    /// An event is only gone if the file was read and it is not in there.
    func openedEvent(_ id: String) -> OpenedEvent {
        guard localEventsLoaded else { return .unread }
        return localEvents.first { $0.id == id }.map(OpenedEvent.found) ?? .gone
    }

    private func failure(of source: LocalSource) -> ReadFailure? {
        guard case let .failed(failure) = reads[source] else { return nil }
        return failure
    }

    /// `shown` are the sources with rows on the screen, which are then older than the file.
    func readNotice(showing shown: Set<LocalSource> = []) -> ReadNotice? {
        let failed = failedSources
        guard !failed.isEmpty else { return nil }
        func names(_ sources: [LocalSource]) -> String { sources.map(\.rawValue).joined(separator: "과 ") }
        let newer = failed.filter { failure(of: $0) == .newerFormat }, retries = failed.filter { !newer.contains($0) }
        let update = "더 새로운 Dayfold에서 저장했어요. 앱을 업데이트해야 볼 수 있어요."
        var details: [String] = []
        if retries.isEmpty {
            details.append(update)
        } else if !newer.isEmpty {
            details += ["\(names(newer))은 \(update)", "\(names(retries))은 저장된 내용을 확인하지 못했어요."]
        }
        details.append("저장된 파일은 그대로 있어요.")
        let old = failed.filter(shown.contains)
        if !old.isEmpty { details.append("마지막으로 읽은 \(names(old))을 표시하고 있어요.") }
        return ReadNotice(title: "저장한 \(names(failed))을 읽지 못했어요", details: details, retries: retries)
    }

    enum AgendaState: Equatable {
        case localFailure, loading, partial, complete
    }

    func agendaState(queryLoaded: Bool, loadedSelection: Set<String>?, selectedIDs: Set<String>) -> AgendaState {
        guard failedSources.isEmpty else { return .localFailure }
        guard localEventsLoaded, journalLoaded, queryLoaded else { return .loading }
        return missesCalendars(queryLoaded: queryLoaded, loadedSelection: loadedSelection, selectedIDs: selectedIDs)
            ? .partial : .complete
    }

    /// A finished query can still be missing one or more selected calendars, whatever became of the local files.
    func missesCalendars(queryLoaded: Bool, loadedSelection: Set<String>?, selectedIDs: Set<String>) -> Bool {
        queryLoaded && !selectedIDs.isEmpty && loadedSelection != selectedIDs
    }

    private mutating func record(_ result: ReadResult, for source: LocalSource) {
        reads[source] = result
        if result != .loaded { showsReadAlert = true }
        else if failedSources.isEmpty { showsReadAlert = false }
    }

    private mutating func record(_ error: Error, for source: LocalSource) {
        record(.failed(error is NewerFormatError ? .newerFormat : .unreadable), for: source)
    }

    /// A save reads the whole file first, so its success also ends an earlier failure.
    mutating func savedEvents(_ events: [DayEvent]) {
        localEvents = events
        record(.loaded, for: .events)
    }

    mutating func reloadEvents(_ load: () throws -> [DayEvent]) {
        do {
            localEvents = try load()
            record(.loaded, for: .events)
        } catch {
            record(error, for: .events)
        }
    }

    mutating func reloadJournal(_ load: () throws -> (entries: [JournalEntry], routines: RoutineState, lessons: [LessonPass])) {
        do {
            (journalEntries, routineState, lessonPasses) = try load()
            record(.loaded, for: .journal)
        } catch {
            record(error, for: .journal)
        }
    }

    var localChanged = true
    var calendarChanged = false
    var isLocked = false
    private var lastCalendarAccess: Bool?
    var hasActivated: Bool { lastCalendarAccess != nil }

    mutating func enterBackground() {
        guard hasActivated else { return }
        localChanged = true
        calendarChanged = true
    }

    mutating func activate(unlocked: Bool, calendarAccess: Bool, calendarsSelected: Bool)
        -> (readLocal: Bool, refreshCalendar: Bool) {
        isLocked = !unlocked
        let readLocal = unlocked && (localChanged || !failedSources.isEmpty)
        // The view requests its initial month as soon as the first activation completes.
        let accessChanged = lastCalendarAccess.map { $0 != calendarAccess } ?? false
        let refreshCalendar = calendarsSelected && (calendarChanged || accessChanged)
        localChanged = !unlocked
        calendarChanged = false
        lastCalendarAccess = calendarAccess
        return (readLocal, refreshCalendar)
    }
}

private extension EnvironmentValues {
    var hasTrailingSystemBar: Bool {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge == .trailing }
        return false
    }
}

/// It belongs to whatever is in front: a sheet would hide an alert of the home.
private struct NoticeAlert: ViewModifier {
    let message: String?
    let onClose: () -> Void

    func body(content: Content) -> some View {
        // Once the message has moved to another place, the alert that goes away here must not erase it.
        content.alert("Dayfold", isPresented: Binding(get: { message != nil }, set: { if !$0, message != nil { onClose() } })) {
            Button("확인", action: onClose)
        } message: {
            Text(message ?? "")
        }
    }
}

struct DayfoldHome: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.hasTrailingSystemBar) private var hasTrailingSystemBar
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("recentCategory") private var recentCategory = EventCategory.personal.rawValue
    @State private var selectedDay = Date()
    @State private var calendarRole = CalendarRole.all
    @State private var hiddenCategories: Set<EventCategory> = []
    @State private var deviceEvents: [DayEvent] = []
    @State private var activityReadingArchive = false
    @State private var featureDraftDirty = false
    @State private var sheet: HomeSheet?
    // It stays in front for a moment after `sheet` is nil. An alert shown then would close with it.
    @State private var sheetInFront = false
    @State private var catalogSelection: RecordLibrary?
    @State private var workoutSelection: WorkoutSelection?
    @State private var workoutSheetDirty = false
    @State private var archiveDraft: ArchiveDraft?
    @State private var showingArchivePayments = false
    @State private var inboxEntry: JournalEntry?
    @State private var journalSheetDirty = false
    @State private var deferredJournalURL: URL?
    @State private var editor: EditorDestination?
    @State private var editorDirty = false
    @State private var editorRevision = 0
    @State private var agendaMode: AgendaMode = .day
    @State private var pendingAction: HomeAction?
    @State private var searchSelection: HomeAction?
    @State private var loadedQuery: CalendarQuery?
    @State private var loadedSelection: Set<String>?
    @State private var readIDs: Set<String>?
    @State private var errorMessage: String?
    @State private var calendarRevision = 0
    @State private var routeTask: Task<Void, Never>?
    @State private var lastDay = Calendar.current.dateComponents([.year, .month, .day], from: Date())
    @State private var lastZone = TimeZone.current
    @State private var backgroundDay: Date?
    @State private var refreshState = HomeRefreshState()

    private var localEvents: [DayEvent] { refreshState.localEvents }
    private var journalEntries: [JournalEntry] { refreshState.journalEntries }
    private var routineState: RoutineState { refreshState.routineState }
    private var lessonPasses: [LessonPass] { refreshState.lessonPasses }

    init(editing event: DayEvent? = nil) {
        if let event {
            _selectedDay = State(initialValue: event.start)
            _editor = State(initialValue: .edit(event))
        }
    }

    private var usesTwoPanes: Bool { widthClass == .regular && !typeSize.isAccessibilitySize }

    private var query: CalendarQuery {
        let start = Calendar.current.dateInterval(of: .month, for: selectedDay)?.start ?? selectedDay
        return CalendarQuery(startOfMonth: start, revision: calendarRevision)
    }

    private var showsCalendarResult: Bool {
        query.canShow(loadedQuery, readFor: readIDs, selectedIDs: DeviceCalendars.selectedIDs)
    }

    var body: some View {
        GeometryReader { window in
            let usesSideActions = widthClass == .regular || hasTrailingSystemBar
            let systemBarWidth = usesSideActions && hasTrailingSystemBar ? window.safeAreaInsets.trailing : 0
            // Measure halfway across the whole window, including the system column on either side.
            let windowMidX = (window.size.width + window.safeAreaInsets.trailing - window.safeAreaInsets.leading) / 2
            HStack(spacing: 0) {
                homeContent(usesSideActions: usesSideActions, windowMidX: windowMidX)
                if usesSideActions {
                    // The keyboard, unlike the home indicator, takes more room than the status column.
                    let raisedKeyboard = systemBarWidth > 0 && window.safeAreaInsets.bottom > systemBarWidth
                        && !usesTwoPanes && editor != nil
                    sideActions.frame(minWidth: systemBarWidth)
                        .padding(.bottom, raisedKeyboard ? 8 : 0)
                        .frame(maxHeight: .infinity, alignment: raisedKeyboard ? .bottom : .center)
                        .accessibilityHidden(sheet != nil)
                }
            }
            .opacity(refreshState.isLocked ? 0 : 1)
            .accessibilityHidden(refreshState.isLocked)
            .allowsHitTesting(!refreshState.isLocked)
            .background(calendarRole == .all ? Color(uiColor: .systemGroupedBackground) : Color.dayfoldPaper)
            // Share the status column on Duo. The buttons and their hit areas move together.
            .ignoresSafeArea(.container, edges: systemBarWidth > 0 ? .trailing : [])
            .alert("작성 중인 변경을 버릴까요?", isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ), presenting: pendingAction) { action in
                Button("계속 작성", role: .cancel) {}
                Button("변경 버리고 이동", role: .destructive) { perform(action) }
            }
        }
        .sheet(item: $sheet, onDismiss: {
            sheetInFront = false
            finishSearch()
        }) { destination in
            sheetContent(destination)
                .onAppear { sheetInFront = true }
                .modifier(NoticeAlert(message: sheet != nil && catalogSelection == nil ? noticeMessage : nil, onClose: dismissAlert))
        }
        .task(id: refreshState.hasActivated ? query : nil) {
            guard refreshState.hasActivated else { return }
            let requested = query
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                  !DeviceCalendars.selectedIDs.isEmpty else {
                deviceEvents = []
                loadedSelection = nil
                readIDs = DeviceCalendars.selectedIDs
                loadedQuery = requested
                return
            }
            guard let window = requested.window else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                DeviceCalendars.snapshot(from: window.start, to: window.end)
            }.value
            if !Task.isCancelled {
                deviceEvents = loaded.events
                loadedSelection = loaded.isComplete ? loaded.selected : nil
                readIDs = loaded.selected
                loadedQuery = requested
            }
        }
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .background {
                backgroundDay = Date()
                refreshState.enterBackground()
            } else if phase == .active {
                updateSelectedDay()
                if let backgroundDay, !Calendar.current.isDateInToday(backgroundDay), !editorDirty {
                    selectedDay = Date()
                    agendaMode = .day
                    if case .edit = editor { closeEditor() }
                    if sheet == .search { sheet = nil }
                }
                backgroundDay = nil
                activateHome()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if phase == .active { activateHome() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            refreshState.isLocked = true
            refreshState.localChanged = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            updateSelectedDay()
            refreshState.localChanged = true
            refreshState.calendarChanged = true
            if phase == .active { activateHome() }
            // Local all-day events also move when the civil clock changes.
            if phase != .active || DeviceCalendars.selectedIDs.isEmpty {
                WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            if phase != .active { refreshState.calendarChanged = true }
            else if !DeviceCalendars.selectedIDs.isEmpty { refreshDeviceCalendars() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutCheckInDidChange)) { _ in
            if phase == .active && UIApplication.shared.isProtectedDataAvailable { reloadEvents() }
            else { refreshState.localChanged = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dayfoldPaymentImported).receive(on: RunLoop.main)) { _ in
            if phase == .active && UIApplication.shared.isProtectedDataAvailable { reloadJournal() }
            else { refreshState.localChanged = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutCheckInOpen)) { _ in
            receiveNotificationNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutNotificationIssue)) { _ in
            receiveNotificationNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .routineNotificationOpen)) { _ in
            receiveNotificationNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .routineNotificationIssue)) { _ in
            receiveNotificationNavigation()
        }
        .onOpenURL(perform: open)
        .modifier(NoticeAlert(message: sheet == nil && !sheetInFront ? noticeMessage : nil, onClose: dismissAlert))
    }

    @ViewBuilder private func sheetContent(_ destination: HomeSheet) -> some View {
        switch destination {
        case .settings:
            DayfoldSettings(onImport: importFile, onCalendarChange: refreshDeviceCalendars)
        case .search:
            EventSearch(events: localEvents + deviceEvents, entries: journalEntries, onSelect: { event in
                searchSelection = .editor(.edit(event), selectStartDay: true)
                sheet = nil
            }, onJournal: selectJournalFromSheet)
        case let .library(library):
            libraryDetail(library)
        case .libraryIndex:
            RecordLibraryIndex { catalogSelection = $0 }
                .accessibilityHidden(catalogSelection != nil)
                .sheet(item: $catalogSelection) { library in
                    libraryDetail(library)
                        .modifier(NoticeAlert(message: sheet != nil && catalogSelection != nil ? noticeMessage : nil, onClose: dismissAlert))
                }
        case .workoutSync:
            WorkoutCalendarSync(day: selectedDay, events: localEvents) { updated, original in
                do { try commit(updated, replacing: original) }
                catch { reloadEvents(); throw error }
            }
        case .agendaFilter:
            AgendaCategoryFilter(hiddenCategories: $hiddenCategories)
        case let .lesson(id):
            lessonLibrary(id)
        case .routineManager:
            RoutineManager(state: routineState, onAdd: startRoutine, onEdit: editRoutine)
        case let .readingCheck(routine, day):
            RoutineReadingCheck(routine: routine, day: day, onSave: { page, note in
                try completeRoutine(routine, day: day, page: page, note: note)
            }, onClose: { sheet = nil }, onDirtyChange: updateFeatureDraft)
        }
    }

    private var noticeMessage: String? {
        if let errorMessage { return errorMessage }
        guard refreshState.showsReadAlert, let notice = refreshState.readNotice() else { return nil }
        return ([notice.title] + notice.details).joined(separator: "\n")
    }

    private func dismissAlert() {
        errorMessage = nil
        refreshState.dismissReadAlert()
    }

    private func readNotice(in period: DateInterval, hiding hidden: Set<EventCategory>,
                            showsJournal: Bool) -> HomeRefreshState.ReadNotice? {
        var shown: Set<HomeRefreshState.LocalSource> = showsJournal ? [.journal] : []
        if refreshState.hasEvents(in: period, hiding: hidden) { shown.insert(.events) }
        return refreshState.readNotice(showing: shown)
    }

    private func retry(_ source: HomeRefreshState.LocalSource) {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        switch source {
        case .events: reloadEvents()
        case .journal: reloadJournal()
        }
    }

    // A role calendar adds up what it shows. Drawn from an earlier read, even its zeros are old.
    private var roleReadNotice: HomeRefreshState.ReadNotice? {
        var shown: Set<HomeRefreshState.LocalSource> = []
        switch calendarRole {
        case .workout:
            if refreshState.knowsWorkouts {
                shown.insert(.events)
                if lessonPasses.contains(where: \.isWorkoutPass) { shown.insert(.journal) }
            }
        case .activity, .reading, .expense:
            if refreshState.hasJournalRows { shown.insert(.journal) }
        case .all:
            break
        }
        return refreshState.readNotice(showing: shown)
    }

    private func homeContent(usesSideActions: Bool, windowMidX: CGFloat) -> some View {
        GeometryReader { geometry in
            let agendaState = refreshState.agendaState(queryLoaded: showsCalendarResult,
                                                       loadedSelection: loadedSelection,
                                                       selectedIDs: DeviceCalendars.selectedIDs)
            let wide = usesTwoPanes
            let hideAgenda = !wide && editor != nil
            let split = wide && (calendarRole == .all || editor != nil)
            let width = geometry.size.width.isFinite ? max(0, geometry.size.width) : 0
            let listWidth = split ? min(width, max(0, windowMidX - 0.5)) : width
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    roleHeader(showsActions: !usesSideActions)
                    if calendarRole == .all {
                        agenda(showsInlineActions: !usesSideActions, split: wide, state: agendaState)
                    } else {
                        roleCalendar(isWide: wide && editor == nil)
                    }
                }
                    .frame(width: listWidth)
                    .opacity(hideAgenda ? 0 : 1)
                    .accessibilityHidden(hideAgenda || sheet != nil)
                    .allowsHitTesting(!hideAgenda)
                if split {
                    Rectangle().fill(Color(uiColor: .separator)).frame(width: 1).offset(x: listWidth)
                        .accessibilityHidden(true)
                }
                // Keep the same editor and text controls mounted while the display changes size.
                if let editor {
                    editorView(editor)
                        .id("\(editor.id)/\(editorRevision)")
                        .frame(maxWidth: .infinity)
                        .padding(.leading, wide ? listWidth + 1 : 0)
                        .accessibilityHidden(sheet != nil)
                } else if wide && calendarRole == .all {
                    AgendaDayOverview(events: localEvents + deviceEvents, selectedDay: selectedDay,
                                      agendaState: agendaState, onPlanBlock: planBlock,
                                      journalEntries: journalEntries, onOpenJournal: { openJournal($0) },
                                      routineState: routineState,
                                      onAddRoutine: startRoutine, onManageRoutines: { sheet = .routineManager },
                                      onEditRoutine: editRoutine, onCheckRoutine: checkRoutine,
                                      onRoutineChange: updateRoutines, onRoutineDraftChange: updateFeatureDraft,
                                      lessonPasses: lessonPasses)
                        .frame(maxWidth: .infinity)
                        .padding(.leading, listWidth + 1)
                        .accessibilityHidden(sheet != nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func roleHeader(showsActions: Bool) -> some View {
        let stacked = calendarRole == .all && typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            CalendarRoleMenu(selected: calendarRole) { navigate(.selectCalendar($0, nil)) }
                .layoutPriority(1)
            if !stacked { Spacer(minLength: 0) }
            if stacked {
                agendaModeMenu
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if calendarRole == .all {
                // The views are short words, so they sit side by side as tabs until large text needs the menu.
                ViewThatFits(in: .horizontal) {
                    agendaModeTabs
                    agendaModeMenu
                }
            } else if showsActions {
                HStack(spacing: 0) {
                    roleAddButton
                    Menu {
                        Button { sheet = .search } label: { Label("검색", systemImage: "magnifyingglass") }
                        Button { sheet = .libraryIndex } label: { Label("기록 목록", systemImage: "rectangle.stack") }
                            .accessibilityIdentifier("openRecordLibraries")
                        Button { sheet = .settings } label: { Label("설정", systemImage: "gearshape") }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("더보기")
                }
                .font(.body.weight(.semibold))
                // Two 44-point buttons stand side by side. Larger symbols run into each other.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .dayfoldGlass(in: Capsule(), tint: .dayfoldGlassTint)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .background(calendarRole == .all ? Color(uiColor: .systemGroupedBackground) : .dayfoldPaper)
    }

    private var agendaModeTabs: some View {
        Picker("캘린더 보기", selection: $agendaMode) {
            ForEach(AgendaMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .frame(minHeight: 44)
        .accessibilityIdentifier("agenda_mode")
    }

    private var agendaModeMenu: some View {
        Menu {
            ForEach(AgendaMode.allCases) { mode in
                Button {
                    agendaMode = mode
                } label: {
                    if mode == agendaMode {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
                .accessibilityIdentifier("agendaMode-" + mode.rawValue)
            }
        } label: {
            HStack(spacing: 5) {
                Text(agendaMode.title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(Color.dayfoldAccent)
        .accessibilityLabel("캘린더 보기")
        .accessibilityValue(agendaMode.title)
        .accessibilityIdentifier("agenda_mode")
    }

    @ViewBuilder
    private var roleAddButton: some View {
        switch calendarRole {
        case .all:
            QuickAddMenu(onPlan: { planDay(selectedDay) }, onRecord: startQuickRecord,
                         onAddJournal: { startJournal(kind: $0) }, onAddRoutine: startRoutine)
        case .workout where agendaCalendar.isDateInToday(selectedDay):
            Menu {
                Button(action: addWorkout) { Label("운동 기록", systemImage: "checkmark.circle") }
                Button { navigate(.editor(.workout(selectedDay, planned: true))) } label: {
                    Label("운동 일정 잡기", systemImage: "calendar.badge.plus")
                }
            } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
            .accessibilityLabel("운동 추가")
            .accessibilityIdentifier("roleAdd")
        case .workout:
            roleAdd("운동 추가", action: addWorkout)
        case .activity:
            roleAdd("활동 등록", action: startActivity)
        case .expense:
            roleAdd("지출 추가") { startJournal(kind: .expense) }
        case .reading:
            roleAdd(isFutureDay ? "독서 루틴 등록" : "독서 기록 추가") {
                if isFutureDay {
                    var reading = DayRoutine(title: "", weekdays: [agendaCalendar.component(.weekday, from: selectedDay)],
                                             startDay: DayRoutine.dayKey(selectedDay))
                    reading.isReading = true
                    showRoutineEditor(reading, existing: false)
                } else { addJournal(.reading, on: selectedDay) }
            }
        }
    }

    private func roleAdd(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "plus").frame(width: 44, height: 44) }
            .accessibilityLabel(title)
            .accessibilityIdentifier("roleAdd")
    }

    private var roleDay: Binding<Date> {
        Binding(get: { selectedDay }, set: { day in
            if !agendaCalendar.isDate(day, inSameDayAs: selectedDay) { navigate(.selectDay(day)) }
        })
    }

    private func roleCalendar(isWide: Bool) -> some View {
        ScrollView {
            if let notice = roleReadNotice {
                AgendaCard(notice, onRetry: retry).padding(.horizontal, 16).padding(.top, 6)
            }
            Group {
                switch calendarRole {
                case .workout where !refreshState.knowsWorkouts:
                    // Lessons are in the other file. Next to them this calendar would count the unread workouts as none.
                    if lessonPasses.contains(where: \.isWorkoutPass) {
                        Button { openLesson(nil) } label: { Label("레슨 이용권", systemImage: "ticket").frame(minHeight: 44) }
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("workoutCalendarLessons")
                    }
                case .workout:
                    WorkoutCalendarView(events: localEvents, passes: lessonPasses, day: roleDay,
                                        onAdd: addWorkout, onOpen: { navigate(.editor(.edit($0))) },
                                        onImport: { sheet = .workoutSync }, onLessons: { openLesson(nil) },
                                        onOpenLesson: { sheet = .lesson($0) }, isWide: isWide)
                case _ where !refreshState.journalLoaded && !refreshState.hasJournalRows:
                    EmptyView()
                case .reading:
                    ReadingCalendarView(entries: journalEntries, routines: routineState, day: roleDay,
                                        onAdd: { addJournal(.reading, on: $0) }, onOpen: { openJournal($0) }, onChange: reloadJournal,
                                        isWide: isWide, onRoutine: checkRoutine)
                case .expense:
                    ExpenseCalendarView(entries: journalEntries, day: roleDay,
                                        onAdd: { addJournal(.expense, on: $0) }, onOpen: { openJournal($0) },
                                        onInbox: { sheet = .library(.payments) }, isWide: isWide)
                case .activity:
                    ActivityCalendarView(state: routineState, day: roleDay, onCheck: checkRoutine,
                                         onEdit: editRoutine, onAdd: startActivity, onChange: updateRoutines,
                                         onDirtyChange: updateFeatureDraft, isWide: isWide)
                case .all:
                    EmptyView()
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 24)
        }
        .id(calendarRole)
        .background(Color.dayfoldPaper)
        .accessibilityIdentifier(calendarRole.screenID)
    }

    private func addJournal(_ kind: JournalKind, on day: Date) {
        navigate(.editor(.journal(newJournal(kind: kind, day: day), existing: false, returnTo: nil)))
    }

    private var isFutureDay: Bool {
        agendaCalendar.compare(selectedDay, to: Date(), toGranularity: .day) == .orderedDescending
    }

    private func addWorkout() {
        navigate(.editor(.workout(selectedDay, planned: isFutureDay)))
    }

    private var sideActions: some View {
        sideActionButtons
            .dayfoldGlass(in: Capsule(), tint: .dayfoldGlassTint)
            .padding(.horizontal, 5)
    }

    private var sideActionButtons: some View {
        VStack(spacing: 2) {
            roleAddButton
            if calendarRole != .all {
                Button { sheet = .libraryIndex } label: {
                    Image(systemName: "rectangle.stack")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("기록 목록")
                .accessibilityIdentifier("openRecordLibraries")
            }
            Button { sheet = .search } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("일정과 기록 검색")
            .accessibilityIdentifier("openSearch")
            Button { sheet = .settings } label: {
                Image(systemName: "gearshape")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("설정")
            .accessibilityIdentifier("openSettings")
        }
        .font(.body.weight(.semibold))
        .buttonStyle(.plain)
        .padding(3)
    }

    private var selectedEventID: String? {
        if case let .edit(event) = editor { return event.id }
        return nil
    }

    private func planBlock(_ start: Date, _ end: Date) {
        navigate(.editor(.add(start, end: end)))
    }

    private func planDay(_ day: Date) {
        navigate(.editor(.add(suggestedStart(on: day))))
    }

    private func suggestedStart(on day: Date) -> Date {
        let calendar = Calendar.autoupdatingCurrent
        let now = Date()
        let minutes = calendar.isDate(day, inSameDayAs: now)
            ? min(1439, ((calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) + 14) / 15) * 15)
            : 9 * 60
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    private func startQuickRecord() {
        navigate(.editor(.quickRecord(Date())))
    }

    private func showRoutineEditor(_ routine: DayRoutine, existing: Bool) {
        let action = HomeAction.editor(.routine(routine, existing: existing))
        if sheet == .routineManager {
            searchSelection = action
            sheet = nil
        } else {
            navigate(action)
        }
    }

    private func startRoutine() {
        let routine = DayRoutine(title: "", weekdays: Set(1...7), startDay: DayRoutine.dayKey(selectedDay))
        showRoutineEditor(routine, existing: false)
    }

    private func startActivity() {
        var activity = DayRoutine(title: "", weekdays: [], startDay: DayRoutine.dayKey(selectedDay))
        activity.isOnDemand = true
        showRoutineEditor(activity, existing: false)
    }

    private func editRoutine(_ routine: DayRoutine) {
        guard let current = routineState.routines.first(where: { $0.id == routine.id }),
              current.archivedDay == nil else { return }
        showRoutineEditor(current, existing: true)
    }

    private func checkRoutine(_ routine: DayRoutine, on day: Date) {
        guard routineState.check(routine, on: day) == nil else { return }
        if routine.isReading {
            sheet = .readingCheck(routine, day)
        } else {
            do { try completeRoutine(routine, day: day, page: nil, note: "") }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func completeRoutine(_ routine: DayRoutine, day: Date, page: Int?, note: String) throws {
        updateRoutines(try JournalStore.completeRoutine(routine, on: day, page: page, note: note))
        if routine.isReading { reloadJournal() }
    }

    private func updateRoutines(_ state: RoutineState) {
        refreshState.routineState = state
        RoutineNotifications.shared.refresh()
        endJournalFailure()
    }

    private func updateEntries(_ entries: [JournalEntry]) {
        refreshState.journalEntries = entries
        endJournalFailure()
    }

    // A save reads the whole file first, so its success ends an earlier failure. The rest of the file is still to be shown.
    private func endJournalFailure() {
        if refreshState.failedSources.contains(.journal) { reloadJournal() }
    }

    private func openLesson(_ pass: LessonPass?) {
        sheet = pass.map { .lesson($0.id) } ?? .library(.lessons)
    }

    private func lessonLibrary(_ id: UUID?) -> some View {
        LessonPassLibrary(initialPassID: id, passes: lessonPasses, entries: journalEntries,
                          onChange: reloadJournal, onDirtyChange: updateFeatureDraft)
    }

    private func updateFeatureDraft(_ dirty: Bool) {
        let wasDirty = featureDraftDirty
        featureDraftDirty = dirty
        if wasDirty && !dirty { resumeLibraryNavigation() }
    }

    private func newJournal(kind: JournalKind, day: Date, event: DayEvent? = nil) -> JournalEntry {
        var entry = JournalEntry(day: day, kind: kind, eventID: event?.id, eventTitle: event?.title)
        if kind == .expense { entry.addPaymentTime() }
        return entry
    }

    private func startJournal(kind: JournalKind? = nil, for event: DayEvent? = nil) {
        let day: Date
        if let event, let interval = agendaCalendar.dateInterval(of: .day, for: selectedDay),
           !(event.start < interval.end && event.end > interval.start) {
            day = event.start
        } else {
            day = selectedDay
        }
        let category = kind ?? (event?.title.contains("면접") == true ? .interview : .memo)
        let entry = newJournal(kind: category, day: day, event: event)
        navigate(.editor(.journal(entry, existing: false, returnTo: event)))
    }

    private func openJournal(_ entry: JournalEntry, from event: DayEvent? = nil) {
        navigate(.editor(.journal(entry, existing: true, returnTo: event), selectStartDay: event == nil))
    }

    private func selectJournalFromSheet(_ entry: JournalEntry) {
        searchSelection = .editor(.journal(entry, existing: true, returnTo: nil), selectStartDay: true)
        sheet = nil
    }

    private func agenda(showsInlineActions: Bool, split: Bool, state: HomeRefreshState.AgendaState) -> some View {
        let agendaDay = Binding(get: { selectedDay }, set: { date in
            guard !Calendar.current.isDate(date, inSameDayAs: selectedDay) else { return }
            navigate(.selectDay(date))
        })
        return AgendaView(events: localEvents + deviceEvents, selectedDay: agendaDay, mode: agendaMode,
                          hiddenCategories: $hiddenCategories, onOpenDay: { navigate(.showDay($0)) },
                          onFilter: { sheet = .agendaFilter },
                          onPlanDay: planDay, onRecord: startQuickRecord, onOpen: { navigate(.editor(.edit($0))) },
                          onPlanBlock: planBlock, agendaState: state,
                          missesCalendars: refreshState.missesCalendars(queryLoaded: showsCalendarResult,
                                                                        loadedSelection: loadedSelection,
                                                                        selectedIDs: DeviceCalendars.selectedIDs),
                          readNotice: { readNotice(in: $0, hiding: hiddenCategories, showsJournal: $1) }, onRetry: retry,
                          onCheckIn: recordCheckIn, showsInlineActions: showsInlineActions,
                          showsDayOverview: !split, selectedEventID: split ? selectedEventID : nil,
                          onSearch: { sheet = .search }, onSettings: { sheet = .settings },
                          journalEntries: journalEntries, onOpenReadingDay: { navigate(.selectCalendar(.reading, $0)) },
                          onAddJournal: { startJournal(kind: $0) }, onShowLibraries: { sheet = .libraryIndex },
                          onOpenJournal: { openJournal($0) },
                          routineState: routineState,
                          onAddRoutine: startRoutine, onManageRoutines: { sheet = .routineManager },
                          onEditRoutine: editRoutine, onCheckRoutine: checkRoutine,
                          onRoutineChange: updateRoutines, onRoutineDraftChange: updateFeatureDraft,
                          lessonPasses: lessonPasses, onOpenLesson: openLesson)
    }

    @ViewBuilder
    private func editorView(_ destination: EditorDestination) -> some View {
        switch destination {
        case let .routine(routine, existing):
            RoutineEditor(routine: routine, isNew: !existing, activityContext: calendarRole == .activity, onSave: { updated in
                updateRoutines(try JournalStore.saveRoutine(updated, replacing: existing ? routine : nil))
                if !existing {
                    let calendar = agendaCalendar
                    if let first = (0..<7).compactMap({ calendar.date(byAdding: .day, value: $0, to: selectedDay) })
                        .first(where: { updated.occurs(on: $0, calendar: calendar) }) {
                        selectedDay = first
                    }
                    if calendarRole == .all { agendaMode = .day }
                }
            }, onArchive: { original in
                updateRoutines(try JournalStore.archiveRoutine(original, on: Date()))
            }, onClose: closeEditor, onDirtyChange: { editorDirty = $0 })
        case let .journal(entry, existing, event):
            journalForm(entry, existing: existing, fixesKind: !existing && event == nil, updateDay: event == nil,
                        onDirtyChange: { editorDirty = $0 }, onClose: { finishJournal(returningTo: event) })
        case let .workout(day, planned):
            if planned {
                scheduleEditor(event: nil, start: suggestedStart(on: day), end: nil, category: .exercise)
            } else {
                let now = Date()
                let initial = agendaCalendar.isDate(day, inSameDayAs: now) ? now : suggestedStart(on: day)
                QuickRecordView(now: now, category: .exercise, events: localEvents, fixesCategory: true, initialEnd: initial,
                                onSave: { value, original in
                                    try save(value, replacing: original)
                                    selectedDay = original?.start ?? QuickRecordDraft.dayForRecord(endingAt: value.end)
                                }, onClose: closeEditor, onDirtyChange: { editorDirty = $0 })
            }
        case let .quickRecord(now):
            QuickRecordView(now: now, category: EventCategory(rawValue: recentCategory) ?? .personal,
                            events: localEvents, onSave: { value, original in
                                try save(value, replacing: original)
                                selectedDay = original?.start ?? QuickRecordDraft.dayForRecord(endingAt: value.end)
                                agendaMode = .day
                            }, onClose: closeEditor, onDirtyChange: { editorDirty = $0 })
        case let .add(from, to, place):
            scheduleEditor(event: nil, start: from, end: to, place: place)
        case let .edit(event):
            scheduleEditor(event: event, start: event.start, end: event.end)
        }
    }

    @ViewBuilder
    private func libraryDetail(_ library: RecordLibrary) -> some View {
        switch library {
        case .payments:
            expenseInbox
        case .places:
            SavedPlacesView(onPlan: { place in
                searchSelection = .editor(.add(suggestedStart(on: selectedDay), place: place))
                sheet = nil
            })
        case .activity:
            ActivityLibrary(state: routineState, day: selectedDay, onChange: updateRoutines,
                            onReading: { activityReadingArchive = true }, onDirtyChange: updateFeatureDraft)
                .accessibilityHidden(activityReadingArchive)
                .sheet(isPresented: $activityReadingArchive) { journalLibrary(.reading) }
        case .lessons:
            lessonLibrary(nil)
        case .workout:
            WorkoutArchive(events: localEvents, onAdd: { workoutSelection = .record },
                           onOpen: { workoutSelection = .edit($0) })
                .accessibilityHidden(workoutSelection != nil)
                .sheet(item: $workoutSelection, onDismiss: {
                    workoutSheetDirty = false
                    resumeLibraryNavigation()
                }) { destination in
                    switch destination {
                    case .record:
                        QuickRecordView(now: Date(), category: .exercise, events: localEvents, fixesCategory: true,
                                        onSave: { try save($0, replacing: $1, selectDay: false) }, onClose: { workoutSelection = nil },
                                        onDirtyChange: { workoutSheetDirty = $0 })
                    case let .edit(event):
                        scheduleEditor(event: event, start: event.start, end: event.end, inWorkoutArchive: true)
                            .sheet(item: $archiveDraft, onDismiss: finishJournalSheet) { draft in
                                archiveEditor(draft, fixesKind: false)
                            }
                    }
                }
        case .reading, .interview, .expense, .memo, .all:
            journalLibrary(library.journalKind)
        }
    }

    private func journalLibrary(_ kind: JournalKind?) -> some View {
        JournalArchive(entries: journalEntries, day: selectedDay, fixedKind: kind, onAdd: { category, day, filter in
            var entry = newJournal(kind: category, day: day)
            if let filter {
                if category == .expense { entry.detail = filter == "미분류" ? "" : filter }
                else { entry.subject = filter }
            }
            archiveDraft = ArchiveDraft(entry: entry, existing: false)
        }, onPayments: { showingArchivePayments = true }, onOpen: { entry in
            if kind == nil && catalogSelection == nil { selectJournalFromSheet(entry) }
            else { archiveDraft = ArchiveDraft(entry: entry, existing: true) }
        })
        .accessibilityHidden(archiveDraft != nil || showingArchivePayments)
        .sheet(item: $archiveDraft, onDismiss: finishJournalSheet) { draft in
            archiveEditor(draft, fixesKind: kind != nil || !draft.existing)
        }
        .sheet(isPresented: $showingArchivePayments) { expenseInbox }
    }

    private func archiveEditor(_ draft: ArchiveDraft, fixesKind: Bool) -> some View {
        journalForm(draft.entry, existing: draft.existing, fixesKind: fixesKind,
                    onDirtyChange: { journalSheetDirty = $0 }, onClose: { archiveDraft = nil })
    }

    private var expenseInbox: some View {
        ExpenseInbox(entries: journalEntries, events: localEvents + deviceEvents,
                     loadedCalendarWindow: loadedQuery == query && loadedSelection == DeviceCalendars.selectedIDs
                         ? loadedQuery?.window : nil, localEventsLoaded: refreshState.localEventsLoaded, onSave: { updated, original in
            do {
                updateEntries(try JournalStore.save(updated, replacing: original))
                if linkedLesson(for: updated.id) != nil { reloadJournal() }
            } catch {
                reloadJournal()
                throw error
            }
        }, onOpen: { inboxEntry = $0 })
        .sheet(item: $inboxEntry, onDismiss: finishJournalSheet) { entry in
            journalForm(entry, existing: true, fixesKind: true,
                        onDirtyChange: { journalSheetDirty = $0 }, onClose: { inboxEntry = nil })
        }
    }

    private func journalForm(_ entry: JournalEntry, existing: Bool, fixesKind: Bool, updateDay: Bool = false,
                             onDirtyChange: @escaping (Bool) -> Void,
                             onClose: @escaping () -> Void) -> JournalEntryEditor {
        let lesson = linkedLesson(for: entry.id)
        return JournalEntryEditor(entry: entry, isNew: !existing, events: localEvents + deviceEvents, entries: journalEntries,
                           onSave: { updated in
            updateEntries(try JournalStore.save(updated, replacing: existing ? entry : nil))
            if lesson != nil { reloadJournal() }
            if updateDay {
                selectedDay = updated.day
                if calendarRole == .all { agendaMode = .day }
            }
        }, onDelete: {
            updateEntries(try JournalStore.delete($0))
            if lesson != nil { reloadJournal() }
        }, onClose: onClose, onDirtyChange: onDirtyChange,
                           calendarRevision: calendarRevision, localEventsLoaded: refreshState.localEventsLoaded, fixesKind: fixesKind,
                           lessonTitle: lesson?.title)
    }

    private func linkedLesson(for expenseID: UUID) -> LessonPass? {
        lessonPasses.first { pass in pass.purchases.contains { $0.expenseID == expenseID } }
    }

    private func scheduleEditor(event: DayEvent?, start: Date, end: Date?, place: SavedPlace? = nil,
                                inWorkoutArchive: Bool = false, category: EventCategory? = nil) -> EventEditor {
        EventEditor(event: event, start: start,
                    lastCategory: category ?? event?.category ?? (place == nil ? EventCategory(rawValue: recentCategory) : .personal) ?? .personal,
                    events: localEvents, end: end, inWorkoutArchive: inWorkoutArchive,
                    onSave: { try save($0, replacing: event, selectDay: !inWorkoutArchive) }, onDelete: delete,
                    onClose: { if inWorkoutArchive { workoutSelection = nil } else { closeEditor() } },
                    onDirtyChange: { if inWorkoutArchive { workoutSheetDirty = $0 } else { editorDirty = $0 } },
                    linkedEntries: event.map { event in journalEntries.filter { $0.eventID == event.id } } ?? [],
                    otherEntries: event?.external == true
                        ? journalEntries.filter { $0.eventID?.hasPrefix("device:") == true && $0.eventID != event?.id } : [],
                    onAddJournal: event.map { event in {
                        if inWorkoutArchive {
                            archiveDraft = ArchiveDraft(entry: newJournal(kind: .memo, day: event.start, event: event), existing: false)
                        } else { startJournal(for: event) }
                    } },
                    onOpenJournal: { entry in
                        if inWorkoutArchive { archiveDraft = ArchiveDraft(entry: entry, existing: true) }
                        else { openJournal(entry, from: event) }
                    }, initialPlace: place)
    }

    private func finishJournal(returningTo event: DayEvent?) {
        closeEditor()
        if let event, let latest = (localEvents + deviceEvents).first(where: { $0.id == event.id }) {
            perform(.editor(.edit(latest)))
        }
    }

    private func closeEditor() {
        editor = nil
        editorDirty = false
    }

    private func finishJournalSheet() {
        journalSheetDirty = false
        resumeLibraryNavigation()
    }

    private var libraryDraftDirty: Bool { journalSheetDirty || workoutSheetDirty || featureDraftDirty }

    private func resumeLibraryNavigation() {
        guard !libraryDraftDirty else { return }
        if let url = deferredJournalURL {
            deferredJournalURL = nil
            open(url)
        }
        receiveNotificationNavigation()
    }

    private func finishSearch() {
        activityReadingArchive = false
        catalogSelection = nil
        workoutSelection = nil
        archiveDraft = nil
        inboxEntry = nil
        showingArchivePayments = false
        if let action = searchSelection {
            searchSelection = nil
            navigate(action)
        }
        receiveNotificationNavigation()
    }

    private func navigate(_ action: HomeAction) {
        if case let .editor(next, selectStartDay) = action, next.id == editor?.id {
            if selectStartDay, case let .edit(event) = next { selectedDay = event.start }
            return
        }
        if editorDirty { pendingAction = action }
        else { perform(action) }
    }

    private func perform(_ action: HomeAction) {
        pendingAction = nil
        editorDirty = false
        switch action {
        case let .editor(destination, selectStartDay):
            editor = destination
            if selectStartDay, case let .edit(event) = destination { selectedDay = event.start }
            if selectStartDay, case let .journal(entry, _, _) = destination { selectedDay = entry.day }
        case let .selectDay(date):
            closeEditor()
            selectedDay = date
        case let .selectCalendar(role, day):
            closeEditor()
            calendarRole = role
            if let day { selectedDay = day }
        case let .showDay(day):
            closeEditor()
            calendarRole = .all
            selectedDay = day
            agendaMode = .day
        case .today:
            closeEditor()
            calendarRole = .all
            selectedDay = Date()
            agendaMode = .day
        }
    }

    private func updateSelectedDay() {
        let now = Date()
        let current = Calendar.current
        let today = current.dateComponents([.year, .month, .day], from: now)
        let zone = TimeZone.current
        guard lastDay != today || lastZone != zone else { return }
        var oldCalendar = current
        oldCalendar.timeZone = lastZone
        let selection = oldCalendar.dateComponents([.year, .month, .day], from: selectedDay)
        if selection == lastDay {
            selectedDay = now
        } else if lastZone != zone, let sameDate = current.date(from: selection) {
            selectedDay = sameDate
        }
        lastDay = today
        lastZone = zone
    }

    private func activateHome() {
        let firstActivation = !refreshState.hasActivated
        let calendarsSelected = !DeviceCalendars.selectedIDs.isEmpty
        let work = refreshState.activate(unlocked: UIApplication.shared.isProtectedDataAvailable,
                                         calendarAccess: EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                                         calendarsSelected: calendarsSelected)
        if work.readLocal {
            reloadEvents()
            reloadJournal()
            // The home keeps saying what it could not read. Only a sheet or an editor in front of it hides that.
            if sheet == nil && (editor == nil || usesTwoPanes) { refreshState.dismissReadAlert() }
            WorkoutNotifications.shared.refresh()
        }
        if work.refreshCalendar {
            refreshDeviceCalendars()
        } else if firstActivation && calendarsSelected {
            // External events or access may have changed while the app wasn't running.
            WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
        }
        receiveNotificationNavigation(eventsAlreadyLoaded: work.readLocal && refreshState.localEventsLoaded)
    }

    private func refreshDeviceCalendars() {
        calendarRevision += 1
        WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
    }

    private func reloadEvents() {
        refreshState.reloadEvents { try DayStore.load() }
        if refreshState.localEventsLoaded, !editorDirty, case let .edit(original) = editor, !original.external,
           let updated = localEvents.first(where: { $0.id == original.id }), original != updated {
            editor = .edit(updated)
            editorRevision += 1
        }
    }

    private func reloadJournal() {
        refreshState.reloadJournal { try JournalStore.snapshot() }
    }

    private func receiveNotificationNavigation(eventsAlreadyLoaded: Bool = false) {
        guard phase == .active, !libraryDraftDirty else { return }
        // Let the reading sheet save or discard its page and quote before opening an alert.
        if case .readingCheck = sheet { return }
        let notifications = WorkoutNotifications.shared
        if UIApplication.shared.isProtectedDataAvailable, let id = notifications.takeOpenedEventID() {
            openLocalEvent(id, alreadyLoaded: eventsAlreadyLoaded)
        }
        if let message = notifications.takeIssue() { errorMessage = message }
        let routines = RoutineNotifications.shared
        if let day = routines.takeOpenedDay() {
            sheet = nil
            navigate(.showDay(day))
        }
        if let message = routines.takeIssue() { errorMessage = message }
    }

    private func recordCheckIn(_ event: DayEvent, _ result: WorkoutCheckIn) {
        do {
            let changed = try DayStore.recordCheckIn(result, eventID: event.id)
            reloadEvents()
            if changed {
                WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
                WorkoutNotifications.shared.refresh()
            } else if localEvents.first(where: { $0.id == event.id })?.checkIn != result {
                errorMessage = "일정이 변경됐어요. 운동 날짜를 다시 확인해 주세요."
            }
        } catch { errorMessage = error.localizedDescription }
    }

    private func commit(_ events: [DayEvent], replacing expected: [DayEvent]) throws {
        try DayStore.save(events, replacing: expected)
        refreshState.savedEvents(events)
        WidgetCenter.shared.reloadTimelines(ofKind: "DayfoldAgenda")
        WorkoutNotifications.shared.refresh()
    }

    private func save(_ event: DayEvent, replacing original: DayEvent?, selectDay: Bool = true) throws {
        let originals = try DayStore.load()
        var records = originals
        if let original {
            guard let index = records.firstIndex(where: { $0.id == original.id }) else { throw EditError.changed }
            records[index] = try mergeEventEdit(event, original: original, latest: records[index])
        } else {
            guard !records.contains(where: { $0.id == event.id }) else { throw EditError.changed }
            records.append(event)
        }
        try commit(records, replacing: originals)
        recentCategory = event.category.rawValue
        if selectDay, original?.start != event.start { selectedDay = event.start }
    }

    private func delete(_ event: DayEvent) throws {
        let originals = try DayStore.load()
        var records = originals
        guard !event.external, let index = records.firstIndex(where: { $0.id == event.id }),
              records[index] == event else { throw EditError.changed }
        records.remove(at: index)
        try commit(records, replacing: originals)
    }

    private func importFile(_ data: Data) throws -> Int {
        let originals = try DayStore.load()
        let merged = try DayStore.importing(data, into: originals)
        let count = merged.count - originals.count
        if count > 0 { try commit(merged, replacing: originals) }
        return count
    }

    private func open(_ url: URL) {
        guard url.scheme?.lowercased() == "dayfold" else { return }
        routeTask?.cancel()
        if libraryDraftDirty {
            deferredJournalURL = url
            return
        }
        switch url.host?.lowercased() {
        case "add":
            let calendar = Calendar.current
            let now = Date()
            let start = calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
            sheet = nil
            navigate(.editor(.add(start)))
        case "today":
            sheet = nil
            navigate(.today)
        case "event":
            guard let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value else { return }
            if !id.hasPrefix("device:") {
                openLocalEvent(id)
                return
            }
            // Re-check selection and calendar access when opening an external widget event.
            routeTask = Task {
                let now = Date()
                let from = Calendar.current.date(byAdding: .day, value: -2, to: now) ?? now
                let to = Calendar.current.date(byAdding: .day, value: 34, to: now) ?? now
                let events = await Task.detached { DeviceCalendars.events(from: from, to: to) }.value
                guard !Task.isCancelled else { return }
                if libraryDraftDirty { deferredJournalURL = url }
                else { display(events.first { $0.id == id }) }
            }
        default: break
        }
    }

    private func openLocalEvent(_ id: String, alreadyLoaded: Bool = false) {
        if !alreadyLoaded { reloadEvents() }
        switch refreshState.openedEvent(id) {
        case let .found(event): display(event)
        case .gone: display(nil)
        case .unread:
            sheet = nil
            // A draft stays in front, and the alert says what could not be read. Otherwise the home does.
            guard !editorDirty else { return }
            perform(.today)
            refreshState.dismissReadAlert()
        }
    }

    private func display(_ event: DayEvent?) {
        guard let event else {
            sheet = nil
            errorMessage = "일정이 삭제됐거나 캘린더에서 볼 수 없어요."
            return
        }
        sheet = nil
        navigate(.editor(.edit(event), selectStartDay: true))
    }
}

// A notification can be answered while an editor holds an unsaved note.
func mergeEventEdit(_ edited: DayEvent, original: DayEvent, latest: DayEvent, now: Date = Date()) throws -> DayEvent {
    var baseline = original
    baseline.checkIn = latest.checkIn
    guard !original.external, edited.id == original.id, latest == baseline else { throw EditError.changed }
    guard original.checkIn != latest.checkIn else { return edited }
    var result = edited
    if edited.checkIn == original.checkIn {
        result.checkIn = edited.category == .exercise && edited.start <= now ? latest.checkIn : nil
    } else if edited.checkIn != latest.checkIn {
        throw EditError.changed
    }
    return result
}

private enum EditError: LocalizedError {
    case changed
    var errorDescription: String? { "일정이 변경됐어요. 최신 일정을 다시 열어 주세요." }
}

private struct EventSearch: View {
    let events: [DayEvent]
    let entries: [JournalEntry]
    let onSelect: (DayEvent) -> Void
    let onJournal: (JournalEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var results: [DayEvent] {
        let words = text.split(whereSeparator: \.isWhitespace)
        return events.filter { event in
            let fields = [event.title, event.location, event.notes, event.category.label].joined(separator: " ")
            return words.allSatisfy { fields.localizedCaseInsensitiveContains(String($0)) }
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private var journalResults: [JournalEntry] {
        entries.reversed().filter { $0.matches(query: text) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("일정, 회사, 책, 메모", text: $text)
                        .focused($focused)
                        .accessibilityIdentifier("searchField")
                }
                .padding(12)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                let foundEvents = results
                let foundEntries = journalResults
                if foundEvents.isEmpty && foundEntries.isEmpty {
                    ContentUnavailableView("검색 결과가 없어요", systemImage: "magnifyingglass",
                                           description: Text("다른 제목이나 메모로 찾아보세요."))
                    Spacer()
                } else {
                    List {
                        if !foundEvents.isEmpty {
                            Section("일정") {
                                ForEach(foundEvents) { event in
                                    Button { onSelect(event) } label: {
                                        HStack {
                                            Image(systemName: event.category.symbol).foregroundStyle(event.category.tint)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(event.title).font(.headline)
                                                Group {
                                                    if event.allDay {
                                                        Text(event.start.formatted(.dateTime.year().month().day()) + " · 종일")
                                                    } else {
                                                        Text(event.start, format: .dateTime.year().month().day().hour().minute())
                                                    }
                                                }
                                                .font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .foregroundStyle(.primary)
                                }
                            }
                        }
                        if !foundEntries.isEmpty {
                            Section("하루 기록") {
                                ForEach(foundEntries) { entry in
                                    JournalEntryRow(entry: entry, showsDate: true, onOpen: onJournal)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .accessibilityIdentifier("journalSearchList")
                }
            }
            .navigationTitle("일정과 기록 검색")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
            .onAppear { focused = true }
        }
    }
}
