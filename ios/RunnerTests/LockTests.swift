import LocalAuthentication
import UIKit
import XCTest

@testable import fc_native

/// What the door of the app knows without a person in front of it.
@MainActor
final class LockTests: XCTestCase {
  func testAbsenceCountsFromLeavingAndNoClockCanChangeIt() {
    var time: Int64 = 1000
    let absences = Absences { time }
    XCTAssertNil(absences.last)
    absences.didEnterBackground()
    time += 61_000
    XCTAssertEqual(absences.last?.millis, 61_000)
    XCTAssertEqual(absences.last?.isErrand, false)
    absences.didEnterBackground()
    XCTAssertEqual(absences.last?.millis, 0)
    XCTAssertEqual(absences.last?.isErrand, false)
  }

  func testTheClockOfThePhoneRuns() {
    let absences = Absences()
    absences.didEnterBackground()
    XCTAssertLessThan(absences.last?.millis ?? .max, 60_000)
  }

  func testAnErrorSaysWhoIsThere() {
    XCTAssertEqual(Owner.meaning(LAError(.passcodeNotSet)), .noLock)
    XCTAssertEqual(Owner.meaning(LAError(.userCancel)), .cancelled)
    XCTAssertEqual(Owner.meaning(LAError(.systemCancel)), .cancelled)
    XCTAssertEqual(Owner.meaning(LAError(.authenticationFailed)), .refused)
    XCTAssertEqual(Owner.meaning(CocoaError(.fileNoSuchFile)), .refused)
  }

  func testTheWayToRecognizeSomebodyHasAName() {
    XCTAssertEqual(Owner.kind(.faceID), .face)
    XCTAssertEqual(Owner.kind(.touchID), .touch)
    XCTAssertEqual(Owner.kind(.none), .code)
  }

  func testTheCoverStaysUntilItIsTakenAway() throws {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = try XCTUnwrap(scene.windows.first { !$0.isHidden })
    let before = window.subviews.count
    let cover = WindowCover()
    defer { cover.set(nil) }
    NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
    XCTAssertEqual(window.subviews.count, before)
    cover.set(NativeCover(color: 0xff00_0000, symbolColor: 0xffff_ffff))
    NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
    XCTAssertEqual(window.subviews.count, before + 1)
    // Too early: the picture for the app switcher is still to be taken.
    cover.reveal()
    XCTAssertEqual(window.subviews.count, before + 1)
    NotificationCenter.default.post(name: UIScene.willEnterForegroundNotification, object: scene)
    XCTAssertEqual(window.subviews.count, before + 1)
    cover.reveal()
    XCTAssertEqual(window.subviews.count, before)
  }

  func testFaceIDIsExplained() throws {
    let text = Bundle.main.object(forInfoDictionaryKey: "NSFaceIDUsageDescription") as? String
    XCTAssertFalse(try XCTUnwrap(text).isEmpty)
  }
}
