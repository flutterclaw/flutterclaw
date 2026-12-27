import XCTest

@testable import fc_native

/// What the app and its extensions must agree on, read from the bundle that was built.
final class BundleTests: XCTestCase {
  private func extensions() throws -> [Bundle] {
    let folder = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
    return try FileManager.default
      .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      // The test itself is here as well.
      .filter { $0.pathExtension == "appex" }
      .compactMap(Bundle.init(url:))
  }

  func testBothExtensionsShareTheGroupAndTheVersion() throws {
    let names = try extensions().compactMap { $0.bundleURL.lastPathComponent }.sorted()
    XCTAssertEqual(names, ["FlutterClawShare.appex", "FlutterClawWidgets.appex"])
    for bundle in try extensions() {
      for key in ["FCAppGroup", "CFBundleShortVersionString", "CFBundleVersion"] {
        let value = bundle.object(forInfoDictionaryKey: key) as? String
        XCTAssertEqual(value, Bundle.main.object(forInfoDictionaryKey: key) as? String, key)
        XCTAssertFalse(value?.isEmpty ?? true, key)
      }
    }
  }

  func testAppGroupCanBeUsed() {
    XCTAssertNotNil(AppGroup.container)
  }

  func testBackgroundTasksAreAnnounced() throws {
    let id = try XCTUnwrap(Bundle.main.bundleIdentifier)
    let permitted = try XCTUnwrap(
      Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
    XCTAssertEqual(Set(permitted), ["\(id).processing", "\(id).refresh", "\(id).turn.*"])
  }

  func testPermissionsAreExplainedInTheLanguageOfTheUser() throws {
    let german = try XCTUnwrap(
      Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
    for key in ["NSMicrophoneUsageDescription", "NSCameraUsageDescription"] {
      let english = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: key) as? String)
      let text = german.localizedString(forKey: key, value: nil, table: "InfoPlist")
      XCTAssertNotEqual(text, key)
      XCTAssertNotEqual(text, english)
    }
  }
}
