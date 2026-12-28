import UIKit
import XCTest

@testable import fc_design

/// The bars of the system beside a sheet that Flutter draws.
@MainActor
final class BarsTests: XCTestCase {
  private let shell: [String: Any] = [
    "tabs": [["id": "chats", "title": "Chats", "symbol": "bubble"]],
    "selected": "chats",
    "sidebar": true,
    "sidebarShown": true,
    "accessory": ["title": "Reading"],
  ]

  func testOnlyTheSidebarStaysBelowASheet() {
    var map: [String: Any] = ["visible": true, "shell": shell]
    let open = ChromeSpec(Payload(map))
    XCTAssertFalse(open.shaded)
    XCTAssertNotNil(open.strip)
    map["visible"] = false
    map["shaded"] = true
    let shaded = ChromeSpec(Payload(map))
    XCTAssertTrue(shaded.shaded)
    XCTAssertFalse(shaded.hidesSidebar)
    // The sidebar goes with the tabs.
    XCTAssertFalse(shaded.hidesTabs)
    XCTAssertNil(shaded.strip)
  }

  func testNothingStaysBelowADialog() {
    let spec = ChromeSpec(Payload(["visible": false]))
    XCTAssertTrue(spec.hidesSidebar)
    XCTAssertTrue(spec.hidesTabs)
    XCTAssertNil(spec.strip)
  }

  func testAShadeIsThereOrNot() throws {
    XCTAssertNil(ChromeShade(Payload(nil)))
    let shade = try XCTUnwrap(
      ChromeShade(Payload(["left": 0.0, "width": 285.0, "color": 0x3300_0000])))
    XCTAssertEqual(shade.width, 285)
    XCTAssertEqual(shade.color, UIColor(red: 0, green: 0, blue: 0, alpha: 0.2))
  }

  func testNothingReachesAShadedSidebar() throws {
    guard #available(iOS 26.0, *) else { throw XCTSkip("Flutter draws the bars there") }
    let overlay = ChromeOverlayView(frame: CGRect(x: 0, y: 0, width: 1210, height: 834))
    let bars = UITabBarController()
    overlay.addSubview(bars.view)
    overlay.bars = bars
    overlay.isShaded = true
    overlay.show(
      ChromeShade(Payload(["left": 0.0, "width": 285.0, "color": 0x3300_0000])))
    XCTAssertTrue(bars.view.accessibilityElementsHidden)
    XCTAssertFalse(bars.view.isUserInteractionEnabled)
    // Flutter gets the touch, whose scrim closes the sheet.
    XCTAssertNil(overlay.hitTest(CGPoint(x: 100, y: 200), with: nil))
    let shade = try XCTUnwrap(overlay.subviews.last)
    XCTAssertEqual(shade.frame, CGRect(x: 0, y: 0, width: 285, height: 834))

    // It is in reach again while the sheet still leaves.
    overlay.isShaded = false
    XCTAssertFalse(bars.view.accessibilityElementsHidden)
    XCTAssertTrue(bars.view.isUserInteractionEnabled)
    XCTAssertFalse(shade.isHidden)
    XCTAssertFalse(shade.isUserInteractionEnabled)
    overlay.show(nil)
    XCTAssertTrue(shade.isHidden)
  }
}
