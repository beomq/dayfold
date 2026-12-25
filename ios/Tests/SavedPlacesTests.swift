import Foundation
import XCTest
@testable import Dayfold

final class SavedPlacesTests: XCTestCase {
    private func temporaryFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func place(_ name: String = "골목책방", address: String = "서울 성동구 골목길 1",
                       latitude: Double? = nil, longitude: Double? = nil,
                       group: String = "성수 산책") -> SavedPlace {
        SavedPlace(name: name, address: address, latitude: latitude, longitude: longitude, group: group)
    }

    func testManualPlaceSurvivesReopenAndCanBeAddedToSchedule() throws {
        let url = temporaryFile()
        XCTAssertTrue(try SavedPlacesStore.load(at: url).isEmpty)
        let manual = place()
        _ = try SavedPlacesStore.save(manual, at: url)
        let reopened = try XCTUnwrap(SavedPlacesStore.load(at: url).first)
        XCTAssertEqual(reopened.id, manual.id)
        XCTAssertEqual(reopened.group, manual.group)
        XCTAssertNil(reopened.latitude)
        XCTAssertNil(reopened.longitude)
        XCTAssertTrue(reopened.scheduleLocation.contains(manual.name))
        XCTAssertTrue(reopened.scheduleLocation.contains(manual.address))
        XCTAssertEqual(place("중앙역 2번 출구", address: "").scheduleLocation, "중앙역 2번 출구")
    }

    func testRepeatedMapResultDoesNotDuplicateNearbyPinInSameGroup() throws {
        let url = temporaryFile()
        let first = place(latitude: 37.5, longitude: 127.02)
        let samePin = place(latitude: 37.50002, longitude: 127.01998)
        _ = try SavedPlacesStore.save(first, at: url)
        let kept = try SavedPlacesStore.save(samePin, at: url)
        XCTAssertEqual(kept.count, 1)
        let otherBranch = place(latitude: 37.53, longitude: 127.07)
        _ = try SavedPlacesStore.save(otherBranch, at: url)
        XCTAssertEqual(try SavedPlacesStore.load(at: url).count, 2)
    }

    func testManualPlacesMatchBothNameAndAddressWithinGroup() throws {
        let url = temporaryFile()
        _ = try SavedPlacesStore.save(place(), at: url)
        _ = try SavedPlacesStore.save(place(), at: url)
        _ = try SavedPlacesStore.save(place(address: "서울 중구 시장길 12"), at: url)
        _ = try SavedPlacesStore.save(place("도서관"), at: url)
        XCTAssertEqual(try SavedPlacesStore.load(at: url).count, 3)
    }

    func testSamePlaceCanBelongToTwoGroupsAndRemovingOneCanBeRetried() throws {
        let url = temporaryFile()
        let walk = place(latitude: 37.5, longitude: 127.02)
        let work = place(latitude: 37.5, longitude: 127.02, group: "회사 모임")
        _ = try SavedPlacesStore.save(walk, at: url)
        let both = try SavedPlacesStore.save(work, at: url)
        XCTAssertEqual(Set(both.map(\.id)), [walk.id, work.id])
        _ = try SavedPlacesStore.delete(walk.id, at: url)
        _ = try SavedPlacesStore.delete(walk.id, at: url)
        XCTAssertEqual(try SavedPlacesStore.load(at: url).map(\.id), [work.id])
    }

    func testEmptyNameAndInvalidCoordinatesPreserveTheSavedList() throws {
        let url = temporaryFile()
        let valid = place()
        _ = try SavedPlacesStore.save(valid, at: url)
        let invalid = [place("  "), place(latitude: 37.5), place(longitude: 127.02),
                       place(latitude: 91, longitude: 127.02), place(latitude: 37.5, longitude: -181)]
        for candidate in invalid {
            XCTAssertThrowsError(try SavedPlacesStore.save(candidate, at: url))
        }
        XCTAssertEqual(try SavedPlacesStore.load(at: url).map(\.id), [valid.id])
    }

    func testCorruptContentsSurviveFailedSaveAndDelete() throws {
        let url = temporaryFile()
        let broken = Data("{".utf8)
        try broken.write(to: url)
        XCTAssertThrowsError(try SavedPlacesStore.load(at: url))
        XCTAssertThrowsError(try SavedPlacesStore.save(place(), at: url))
        XCTAssertThrowsError(try SavedPlacesStore.delete(UUID(), at: url))
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }
}
