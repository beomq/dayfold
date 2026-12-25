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

enum SavedPlacesStore {
    private static let lock = NSLock()
    private enum StoreError: LocalizedError {
        case invalid, damaged
        var errorDescription: String? {
            switch self {
            case .invalid: return "장소 이름과 위치를 확인해 주세요."
            case .damaged: return "저장한 장소를 읽지 못했어요. 기기를 잠금 해제한 뒤 다시 열어 주세요."
            }
        }
    }

    private static func url() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return support.appendingPathComponent("dayfold-places.json")
    }

    static func load() throws -> [SavedPlace] { try load(at: url()) }
    static func save(_ place: SavedPlace) throws -> [SavedPlace] { try save(place, at: url()) }
    static func delete(_ id: UUID) throws -> [SavedPlace] { try delete(id, at: url()) }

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

    static func delete(_ id: UUID, at url: URL) throws -> [SavedPlace] {
        lock.lock()
        defer { lock.unlock() }
        var places = try load(at: url)
        guard let index = places.firstIndex(where: { $0.id == id }) else { return places }
        places.remove(at: index)
        try persist(places, at: url)
        return places
    }

    private static func persist(_ places: [SavedPlace], at url: URL) throws {
        try JSONEncoder().encode(places).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
