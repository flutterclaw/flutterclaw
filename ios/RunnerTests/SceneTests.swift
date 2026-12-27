import Flutter
import XCTest
import fc_design

@testable import Runner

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
