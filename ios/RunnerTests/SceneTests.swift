import Flutter
import XCTest

@testable import Runner
@testable import fc_design

/// The window of the app that runs these tests.
@MainActor
final class SceneTests: XCTestCase {
  private func container() throws -> FcChromeController {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = try XCTUnwrap(scenes.first?.windows.first { $0.rootViewController != nil })
    return try XCTUnwrap(window.rootViewController as? FcChromeController)
  }

  func testWindowShowsTheEngineOfTheProcess() throws {
    let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    XCTAssertTrue(try container().flutter.engine === app.engine)
    XCTAssertNotNil(app.engine.valuePublished(byPlugin: "FcDesignPlugin"))
  }

  /// Otherwise Dart waits for ever for a dialog of a window that is gone.
  func testADialogThatGoesAwayUnseenIsAnswered() {
    var answers: [Any?] = []
    var reply: Reply? = Reply { answers.append($0) }
    XCTAssertNotNil(reply)
    reply = nil
    XCTAssertEqual(answers.count, 1)
    reply = Reply { answers.append($0) }
    reply?.send(1)
    reply = nil
    XCTAssertEqual(answers.count, 2)
    XCTAssertEqual(answers.last as? Int, 1)
  }

  func testBarsOfTheSystemAreAboveFlutter() throws {
    let container = try container()
    XCTAssertTrue(container.children.contains(container.flutter))
    let hasBars = container.children.contains { $0 is UITabBarController }
    if #available(iOS 26.0, *) {
      XCTAssertTrue(hasBars)
    } else {
      XCTAssertFalse(hasBars, "Flutter draws them there")
    }
  }
}
