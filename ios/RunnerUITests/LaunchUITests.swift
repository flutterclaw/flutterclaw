import XCTest

/// Starts the app the way the user does.
@MainActor
final class LaunchUITests: XCTestCase {
  /// Returns when Flutter has drawn something.
  private func launch() -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 60))
    return app
  }

  func testFirstScreenIsDrawnAndSurvivesTheBackground() {
    let app = launch()
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 10))
  }

  /// The app asks for a permission when it needs it, not when it starts.
  func testNothingIsAskedAtLaunch() {
    _ = launch()
    let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    XCTAssertFalse(system.alerts.firstMatch.waitForExistence(timeout: 3))
  }

  /// Flutter draws no element of the type `tabBar`, so one that is found belongs to UIKit.
  func testTabsAreThoseOfTheSystem() throws {
    guard #available(iOS 26.0, *) else {
      throw XCTSkip("Flutter draws the bars before iOS 26")
    }
    let app = launch()
    let bar = app.tabBars.firstMatch
    guard bar.waitForExistence(timeout: 5) else {
      throw XCTSkip("The app shows its setup, which has no tabs")
    }
    let tabs = bar.buttons.allElementsBoundByIndex
    XCTAssertGreaterThan(tabs.count, 1)
    for tab in tabs where tab.isHittable {
      tab.tap()
      XCTAssertTrue(tab.isSelected, tab.label)
    }
  }
}
