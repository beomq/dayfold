import MapKit
import SwiftUI

@MainActor private func failureMessage(_ error: Error) -> String {
    SavedPlacesStore.message(for: error, unlocked: UIApplication.shared.isProtectedDataAvailable)
}

struct SavedPlacesView: View {
    private struct Deletion {
        let removed: RemovedPlace
        let group: String?
        let wasSelected: Bool
    }

    private let actionTitle: String
    private let choose: (SavedPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var places: [SavedPlace] = []
    @State private var group: String?
    @State private var query = ""
    @State private var results: [SavedPlace] = []
    @State private var finishedQuery: String?
    @State private var searchFailed = false
    @State private var selectedID: UUID?
    @State private var loaded = false
    @State private var readFailure: String?
    @State private var changeError: String?
    @State private var deletions: [Deletion] = []
    @State private var saving: SavedPlace?
    @State private var camera: MapCameraPosition = .automatic
    @FocusState private var searching: Bool

    init(onPlan: @escaping (SavedPlace) -> Void) {
        actionTitle = "여기서 약속 잡기"
        choose = onPlan
    }

    init(onPick: @escaping (SavedPlace) -> Void) {
        actionTitle = "이 장소로 지정"
        choose = onPick
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var groups: [String] {
        Set(places.map(\.group).filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    private var visible: [SavedPlace] {
        if !term.isEmpty { return finishedQuery == term ? results : [] }
        return places.filter { group == nil || $0.group == group }.reversed()
    }
    private var selected: SavedPlace? { visible.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                GeometryReader { proxy in
                    if proxy.size.width >= 620 && !typeSize.isAccessibilitySize {
                        HStack(spacing: 0) {
                            candidates(showMap: false).frame(width: proxy.size.width * 0.48)
                            Divider()
                            map
                        }
                    } else {
                        candidates(showMap: true)
                    }
                }
                if let last = deletions.last { undoBar(for: last.removed.place) }
                // Large text needs the room, so there the actions follow the selected row in the list.
                if let selected, !typeSize.isAccessibilitySize {
                    actions(for: selected).padding(.horizontal).padding(.vertical, 8).background(.bar)
                }
            }
            .navigationTitle("가고 싶은 곳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        saving = SavedPlace(name: term, address: "", group: group ?? "")
                    } label: { Label("장소 직접 추가", systemImage: "plus") }
                    .accessibilityIdentifier("placeManualAdd")
                }
            }
            .task { read() }
            .task(id: term) { await search(term) }
            .onChange(of: term) { _, _ in
                if !term.isEmpty { selectedID = nil }
                camera = .automatic
            }
            .onChange(of: group) { _, _ in camera = .automatic }
            .sheet(item: $saving) { place in
                PlaceSaveForm(place: place, groups: groups) { candidate in
                    show(try SavedPlacesStore.save(candidate))
                    group = candidate.group.isEmpty ? nil : candidate.group
                    query = ""
                    selectedID = places.first { $0.group == candidate.group && $0.isSameSite(as: candidate) }?.id
                    camera = .automatic
                    saving = nil
                }
            }
            .alert("장소를 변경하지 못했어요", isPresented: Binding(
                get: { changeError != nil }, set: { if !$0 { changeError = nil } }
            )) { Button("확인") {} } message: { Text(changeError ?? "") }
        }
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("장소 이름이나 주소 검색", text: $query)
                .focused($searching)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("placeSearch")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary).accessibilityLabel("검색 지우기")
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal).padding(.vertical, 8)
    }

    private func candidates(showMap: Bool) -> some View {
        ScrollViewReader { scroll in
            list(showMap: showMap)
                // The bar that appears for a new selection shortens the list and could cover that row.
                .background {
                    if !typeSize.isAccessibilitySize {
                        GeometryReader { proxy in
                            SelectionReveal(selection: selectedID, isListed: selected != nil, size: proxy.size) { scroll.scrollTo($0) }
                        }
                    }
                }
                // Large text puts the actions below the row instead, so the row moves up to show them.
                .task(id: selectedID) {
                    if let selected, typeSize.isAccessibilitySize { scroll.scrollTo(selected.id, anchor: .top) }
                }
        }
    }

    private func list(showMap: Bool) -> some View {
        List {
            if showMap, visible.contains(where: { $0.latitude != nil }) {
                Section {
                    map.frame(height: 180).listRowInsets(EdgeInsets())
                }
            }
            if term.isEmpty && !groups.isEmpty {
                Section {
                    Picker("묶음", selection: $group) {
                        Text("모두 보기").tag(nil as String?)
                        ForEach(groups, id: \.self) { Text($0).tag(Optional($0)) }
                        if places.contains(where: { $0.group.isEmpty }) {
                            Text("묶음 없음").tag(Optional(""))
                        }
                    }
                }
            }
            Section(term.isEmpty ? "저장한 장소" : "지도 검색 결과") {
                if visible.isEmpty {
                    if !term.isEmpty && finishedQuery != term {
                        ProgressView("검색 중")
                    } else if term.isEmpty, let readFailure {
                        Text(readFailure).font(.subheadline).accessibilityIdentifier("placesReadFailure")
                        Button(action: read) { Label("장소 다시 읽기", systemImage: "arrow.clockwise") }
                            .accessibilityIdentifier("placesReload")
                    } else if !term.isEmpty || loaded {
                        Text(term.isEmpty ? "가고 싶은 장소를 검색하거나 +로 직접 추가하세요." :
                                (searchFailed ? "지도를 검색하지 못했어요. +로 장소를 직접 추가할 수 있어요." :
                                    "검색 결과가 없어요. 지역을 함께 입력해 보세요."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ForEach(visible) { place in
                    HStack {
                        Button {
                            searching = false
                            selectedID = place.id
                            if let point = place.coordinate {
                                camera = .region(MKCoordinateRegion(center: point, latitudinalMeters: 1300, longitudinalMeters: 1300))
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(place.name).font(.headline).foregroundStyle(.primary)
                                if !place.address.isEmpty { Text(place.address).font(.caption).foregroundStyle(.secondary) }
                                if term.isEmpty && group == nil && !place.group.isEmpty {
                                    Label(place.group, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("placeRow-" + place.name)
                        if selectedID == place.id {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                .accessibilityLabel("선택됨")
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        if term.isEmpty {
                            Button(role: .destructive) { remove(place) } label: { Label("삭제", systemImage: "trash") }
                                .tint(.red)
                        }
                    }
                    if selectedID == place.id && typeSize.isAccessibilitySize { actions(for: place) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var map: some View {
        if visible.contains(where: { $0.coordinate != nil }) {
            Map(position: $camera, selection: $selectedID) {
                ForEach(visible) { place in
                    if let coordinate = place.coordinate {
                        Marker(place.name, coordinate: coordinate).tag(place.id)
                    }
                }
            }
            .accessibilityLabel("장소 지도")
        } else {
            ContentUnavailableView("지도에 표시할 장소가 없어요", systemImage: "map")
        }
    }

    private func undoBar(for place: SavedPlace) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Text("‘" + place.name + "’ 장소를 지웠어요.")
                .font(.subheadline).lineLimit(3).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("placeRemoved")
            Button("되돌리기", action: undo).buttonStyle(.bordered).accessibilityIdentifier("placeUndo")
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder private func actions(for place: SavedPlace) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 4) {
                chooseButton(for: place)
                HStack(spacing: 10) {
                    directionsLink(for: place)
                    deleteButton(for: place)
                }
                saveButton(for: place)
            }
            .frame(maxWidth: .infinity)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    selectionTitle(for: place)
                    actionButtons(for: place)
                }
                VStack(spacing: 8) {
                    selectionTitle(for: place)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { actionButtons(for: place) }
                        VStack(spacing: 4) { actionButtons(for: place) }
                    }
                }
            }
        }
    }

    private func selectionTitle(for place: SavedPlace) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.headline).lineLimit(2)
                if !place.group.isEmpty { Text(place.group).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("placeSelectedName")
            deleteButton(for: place)
        }
    }

    // A map result is not saved yet, so there is nothing to delete.
    @ViewBuilder private func deleteButton(for place: SavedPlace) -> some View {
        if term.isEmpty {
            Button(role: .destructive) { remove(place) } label: { Label("삭제", systemImage: "trash") }
                .buttonStyle(.bordered).tint(.red)
                .accessibilityLabel(place.name + " 삭제")
                .accessibilityIdentifier("placeDelete")
        }
    }

    @ViewBuilder private func actionButtons(for place: SavedPlace) -> some View {
        chooseButton(for: place)
        saveButton(for: place)
        directionsLink(for: place)
    }

    private func chooseButton(for place: SavedPlace) -> some View {
        Button(actionTitle) { choose(place) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("placeChoose")
    }

    private func saveButton(for place: SavedPlace) -> some View {
        Button {
            var candidate = place
            candidate.group = group ?? place.group
            saving = candidate
        } label: {
            Label(term.isEmpty ? "다른 묶음에 저장" : "후보로 저장", systemImage: "bookmark")
        }
        .buttonStyle(.bordered).accessibilityIdentifier("placeSaveCandidate")
    }

    @ViewBuilder private func directionsLink(for place: SavedPlace) -> some View {
        if let url = place.directionsURL {
            Link(destination: url) { Image(systemName: "arrow.triangle.turn.up.right.diamond") }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44).accessibilityLabel("지도 앱에서 길찾기")
        }
    }

    @MainActor private func search(_ text: String) async {
        finishedQuery = nil
        results = []
        searchFailed = false
        guard !text.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(400))
            try Task.checkCancellation()
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            request.resultTypes = [.address, .pointOfInterest]
            let search = MKLocalSearch(request: request)
            let response = try await withTaskCancellationHandler {
                try await search.start()
            } onCancel: {
                Task { @MainActor in search.cancel() }
            }
            try Task.checkCancellation()
            guard term == text else { return }
            results = response.mapItems.prefix(20).compactMap(SavedPlace.init(mapItem:))
            finishedQuery = text
            camera = .automatic
        } catch {
            guard !Task.isCancelled, term == text else { return }
            searchFailed = (error as? MKError)?.code != .placemarkNotFound
            finishedQuery = text
        }
    }

    private func show(_ latest: [SavedPlace]) {
        places = latest
        loaded = true
        readFailure = nil
        deletions.removeAll { $0.removed.match(in: latest) != nil }
    }

    private func read() {
        do { show(try SavedPlacesStore.load()) }
        catch { readFailure = failureMessage(error) }
    }

    private func remove(_ place: SavedPlace) {
        do {
            let result = try SavedPlacesStore.delete(place.id)
            show(result.places)
            if let removed = result.removed {
                deletions.append(Deletion(removed: removed, group: group, wasSelected: selectedID == place.id))
            }
            if selectedID == place.id { selectedID = nil }
            if let group, !places.contains(where: { $0.group == group }) { self.group = nil }
            camera = .automatic
        } catch { changeError = failureMessage(error) }
    }

    private func undo() {
        guard let last = deletions.last else { return }
        do {
            show(try SavedPlacesStore.restore(last.removed))
            group = last.group
            if last.wasSelected && term.isEmpty { selectedID = last.removed.match(in: places)?.id }
            camera = .automatic
        } catch { changeError = failureMessage(error) }
    }
}

/// Calls back once for each new selection. A row that a filter hides and shows again is not a new one.
/// `size` is what the list gets next to the bars of this selection. UIKit applies it later, and until then
/// the list counts a row that the bar is about to cover as visible and does not scroll.
private struct SelectionReveal: UIViewRepresentable {
    let selection: UUID?
    let isListed: Bool
    let size: CGSize
    let reveal: (UUID) -> Void

    final class Probe: UIView {
        private var latest: SelectionReveal
        private var pending: UUID?

        init(_ initial: SelectionReveal) {
            latest = initial
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func update(_ next: SelectionReveal) {
            if next.selection != latest.selection { pending = next.selection }
            if !next.isListed { pending = nil }
            latest = next
            if pending != nil { setNeedsLayout() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Frames are rounded to pixels.
            guard let id = pending, abs(bounds.width - latest.size.width) < 1, abs(bounds.height - latest.size.height) < 1 else { return }
            pending = nil
            // The list itself is laid out in this same pass.
            DispatchQueue.main.async { [reveal = latest.reveal] in reveal(id) }
        }
    }

    func makeUIView(context: Context) -> Probe { Probe(self) }
    func updateUIView(_ probe: Probe, context: Context) { probe.update(self) }
}

private extension SavedPlace {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init?(mapItem: MKMapItem) {
        guard let name = mapItem.name, !name.isEmpty else { return nil }
        let coordinate: CLLocationCoordinate2D
        let address: String
        if #available(iOS 26.0, *) {
            coordinate = mapItem.location.coordinate
            address = mapItem.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true)
                ?? mapItem.address?.fullAddress ?? ""
        } else {
            let placemark = mapItem.placemark
            coordinate = placemark.coordinate
            address = placemark.title ?? ""
        }
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        self.init(name: name, address: address, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

private struct PlaceSaveForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var place: SavedPlace
    @State private var error: String?
    let groups: [String]
    let onSave: (SavedPlace) throws -> Void

    init(place: SavedPlace, groups: [String], onSave: @escaping (SavedPlace) throws -> Void) {
        _place = State(initialValue: place)
        self.groups = groups
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("장소") {
                    if place.coordinate == nil {
                        TextField("장소 이름", text: $place.name).accessibilityIdentifier("manualPlaceName")
                        TextField("주소 (선택)", text: $place.address).accessibilityIdentifier("manualPlaceAddress")
                    } else {
                        Text(place.name)
                        if !place.address.isEmpty { Text(place.address).foregroundStyle(.secondary) }
                    }
                }
                Section("묶음") {
                    TextField("예: 성수 데이트", text: $place.group).accessibilityIdentifier("placeGroup")
                    if !groups.isEmpty {
                        Menu("기존 묶음에서 선택") {
                            ForEach(groups, id: \.self) { group in Button(group) { place.group = group } }
                        }
                    }
                }
            }
            .navigationTitle("장소 저장").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        do { try onSave(place) }
                        catch { self.error = failureMessage(error) }
                    }
                    .disabled(place.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("placeConfirmSave")
                }
            }
            .alert("저장하지 못했어요", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("확인") {} } message: { Text(error ?? "") }
        }
    }
}
