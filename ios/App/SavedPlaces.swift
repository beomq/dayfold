import Foundation

struct SavedPlace: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var address: String
    var latitude: Double?
    var longitude: Double?
    var group = ""

    var scheduleLocation: String {
        address.isEmpty || address == name ? name : name + " · " + address
    }

    var directionsURL: URL? {
        var link = URLComponents(string: "https://maps.apple.com/")
        let destination: String
        if let latitude, let longitude {
            destination = "\(latitude),\(longitude)"
        } else {
            destination = address.isEmpty ? name : address
        }
        link?.queryItems = [URLQueryItem(name: "daddr", value: destination)]
        return link?.url
    }

    fileprivate var valid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch (latitude, longitude) {
        case (nil, nil): return true
        case let (.some(lat), .some(lon)): return (-90...90).contains(lat) && (-180...180).contains(lon)
        default: return false
        }
    }

    func isSameSite(as other: Self) -> Bool {
        guard name.localizedCaseInsensitiveCompare(other.name) == .orderedSame else { return false }
        if let latitude, let longitude, let lat = other.latitude, let lon = other.longitude {
            return abs(latitude - lat) <= 0.00005 && abs(longitude - lon) <= 0.00005
        }
        return address.localizedCaseInsensitiveCompare(other.address) == .orderedSame
    }
}

/// A deleted place and the places that stood before it, so it can return to the same spot in a newer list.
struct RemovedPlace: Equatable {
    let place: SavedPlace
    fileprivate let preceding: Set<UUID>

    /// The place itself, or the same one saved again in that group. Then there is nothing left to restore.
    func match(in places: [SavedPlace]) -> SavedPlace? {
        places.first { $0.id == place.id || ($0.group == place.group && $0.isSameSite(as: place)) }
    }
}

enum SavedPlacesStore {
    private static let lock = NSLock()
    private enum StoreError: LocalizedError {
        case invalid, damaged
        var errorDescription: String? {
            switch self {
            case .invalid: return "장소 이름과 위치를 확인해 주세요."
            case .damaged: return "저장한 장소 파일이 손상돼 읽지 못했어요. 파일은 그대로 있어요."
            }
        }
    }

    static func message(for error: Error, unlocked: Bool) -> String {
        if let known = error as? StoreError { return known.localizedDescription }
        return unlocked ? "장소 파일을 읽거나 쓰지 못했어요. 파일은 그대로 있어요."
            : "기기가 잠겨 있어 장소 파일을 열지 못했어요. 잠금을 해제한 뒤 다시 시도해 주세요."
    }

    private static func url() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return support.appendingPathComponent("dayfold-places.json")
    }

    static func load() throws -> [SavedPlace] { try load(at: url()) }
    static func save(_ place: SavedPlace) throws -> [SavedPlace] { try save(place, at: url()) }
    static func delete(_ id: UUID) throws -> (places: [SavedPlace], removed: RemovedPlace?) { try delete(id, at: url()) }
    static func restore(_ removed: RemovedPlace) throws -> [SavedPlace] { try restore(removed, at: url()) }

    static func load(at url: URL) throws -> [SavedPlace] {
        do {
            let places = try JSONDecoder().decode([SavedPlace].self, from: Data(contentsOf: url))
            guard places.allSatisfy(\.valid), Set(places.map(\.id)).count == places.count else { throw StoreError.damaged }
            return places
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch is DecodingError {
            throw StoreError.damaged
        }
    }

    // A second open sheet must retain any places saved after it was presented.
    static func save(_ place: SavedPlace, at url: URL) throws -> [SavedPlace] {
        var clean = place
        clean.name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.address = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.group = place.group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.valid else { throw StoreError.invalid }
        lock.lock()
        defer { lock.unlock() }
        var places = try load(at: url)
        if places.contains(where: { $0.group == clean.group && $0.isSameSite(as: clean) }) { return places }
        // A search result can be added to several lists independently.
        if places.contains(where: { $0.id == clean.id }) { clean.id = UUID() }
        places.append(clean)
        try persist(places, at: url)
        return places
    }

    static func delete(_ id: UUID, at url: URL) throws -> (places: [SavedPlace], removed: RemovedPlace?) {
        lock.lock()
        defer { lock.unlock() }
        var places = try load(at: url)
        guard let index = places.firstIndex(where: { $0.id == id }) else { return (places, nil) }
        let removed = RemovedPlace(place: places.remove(at: index), preceding: Set(places[..<index].map(\.id)))
        try persist(places, at: url)
        return (places, removed)
    }

    // The latest list wins: places added or removed since the deletion stay as they are.
    static func restore(_ removed: RemovedPlace, at url: URL) throws -> [SavedPlace] {
        lock.lock()
        defer { lock.unlock() }
        var places = try load(at: url)
        guard removed.match(in: places) == nil else { return places }
        let previous = places.lastIndex(where: { removed.preceding.contains($0.id) })
        places.insert(removed.place, at: previous.map { $0 + 1 } ?? 0)
        try persist(places, at: url)
        return places
    }

    private static func persist(_ places: [SavedPlace], at url: URL) throws {
        try JSONEncoder().encode(places).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
