import CoreLocation
import XCTest

@testable import fc_native

/// Crossings reach Dart, and only somebody who agreed to everything is watched.
@MainActor
final class PlacesTests: XCTestCase {
  private var folder = URL(fileURLWithPath: "/")

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("places-\(UUID().uuidString)", isDirectory: true)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func crossings() -> Crossings { Crossings(journal: EventJournal(folder: folder)) }

  func testACrossingWaitsForDartAndIsToldUntilItIsConfirmed() async throws {
    crossings().send(CrossingRecord(placeId: "home", isInside: true, atMillis: 5))

    // Dart ended before it had stored it.
    var first = crossings().stream().makeAsyncIterator()
    let early = try await first.next()
    let next = crossings()
    var second = next.stream().makeAsyncIterator()
    let late = try await second.next()
    XCTAssertEqual(early?.placeId, "home")
    XCTAssertEqual(early?.isInside, true)
    XCTAssertEqual(early?.atMillis, 5)
    XCTAssertEqual(early?.receipt, late?.receipt)

    next.confirm(try XCTUnwrap(late).receipt)
    let after = EventJournal<CrossingRecord>(folder: folder)
    XCTAssertTrue(after.entries().isEmpty)
  }

  func testWhatCannotBeFinishedIsGivenUp() {
    crossings().send(CrossingRecord(placeId: "home", isInside: false, atMillis: 5))
    let journal = EventJournal<CrossingRecord>(folder: folder)
    for _ in 0..<3 {
      withExtendedLifetime(crossings().stream()) {}
      XCTAssertEqual(journal.entries().count, 1)
    }
    withExtendedLifetime(crossings().stream()) {}
    XCTAssertTrue(journal.entries().isEmpty)
  }

  func testOnlyAlwaysAndExactIsEnough() {
    XCTAssertEqual(Places.access(.notDetermined, isExact: true, wasAsked: false), .notDetermined)
    XCTAssertEqual(Places.access(.authorizedAlways, isExact: true, wasAsked: true), .granted)
    XCTAssertEqual(Places.access(.authorizedAlways, isExact: false, wasAsked: true), .denied)
    XCTAssertEqual(
      Places.access(.authorizedWhenInUse, isExact: true, wasAsked: false), .notDetermined)
    XCTAssertEqual(Places.access(.authorizedWhenInUse, isExact: true, wasAsked: true), .denied)
    XCTAssertEqual(Places.access(.denied, isExact: true, wasAsked: false), .denied)
  }

  func testACircleIsStartedAgainOnlyWhenItChanged() {
    func circle(_ radius: Double) -> CLCircularRegion {
      CLCircularRegion(
        center: CLLocationCoordinate2D(latitude: 40.4, longitude: -3.7), radius: radius,
        identifier: "home")
    }
    XCTAssertTrue(Places.isSame(circle(200), circle(200)))
    XCTAssertFalse(Places.isSame(circle(200), circle(300)))
  }
}
