import MapKit
import SwiftUI

struct SavedPlacesView: View {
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
    @State private var storeError: String?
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
                if let selected { actions(for: selected) }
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
            .task {
                do { places = try SavedPlacesStore.load() }
                catch { storeError = error.localizedDescription }
            }
            .task(id: term) { await search(term) }
            .onChange(of: term) { _, _ in
                if !term.isEmpty { selectedID = nil }
                camera = .automatic
            }
            .onChange(of: group) { _, _ in camera = .automatic }
            .sheet(item: $saving) { place in
                PlaceSaveForm(place: place, groups: groups) { candidate in
                    places = try SavedPlacesStore.save(candidate)
                    group = candidate.group.isEmpty ? nil : candidate.group
                    query = ""
                    selectedID = places.first { $0.group == candidate.group && $0.isSameSite(as: candidate) }?.id
                    camera = .automatic
                    saving = nil
                }
            }
            .alert("장소를 불러오지 못했어요", isPresented: Binding(
                get: { storeError != nil }, set: { if !$0 { storeError = nil } }
            )) { Button("확인") {} } message: { Text(storeError ?? "") }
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
                    } else {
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
                    .swipeActions {
                        if term.isEmpty {
                            Button("삭제", role: .destructive) { remove(place) }
                        }
                    }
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

    private func actions(for place: SavedPlace) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { actionButtons(for: place) }
            VStack(spacing: 4) { actionButtons(for: place) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder private func actionButtons(for place: SavedPlace) -> some View {
        Button(actionTitle) { choose(place) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("placeChoose")
        Button {
            var candidate = place
            candidate.group = group ?? place.group
            saving = candidate
        } label: {
            Label(term.isEmpty ? "다른 묶음에 저장" : "후보로 저장", systemImage: "bookmark")
        }
        .buttonStyle(.bordered).accessibilityIdentifier("placeSaveCandidate")
        if let url = place.directionsURL {
            Link(destination: url) { Image(systemName: "arrow.triangle.turn.up.right.diamond") }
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

    private func remove(_ place: SavedPlace) {
        do {
            places = try SavedPlacesStore.delete(place.id)
            if selectedID == place.id { selectedID = nil }
            if let group, !places.contains(where: { $0.group == group }) { self.group = nil }
            camera = .automatic
        } catch { storeError = error.localizedDescription }
    }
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
                        catch { self.error = error.localizedDescription }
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
