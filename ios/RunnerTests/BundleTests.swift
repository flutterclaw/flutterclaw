import XCTest

@testable import Runner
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

  func testNoBackupCopiesWhatLinksThisPhoneToAccounts() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let support = root.appendingPathComponent("support", isDirectory: true)
    let documents = root.appendingPathComponent("documents", isDirectory: true)
    let linked = [
      support.appendingPathComponent("flutterclaw/whatsapp", isDirectory: true),
      documents.appendingPathComponent("whatsapp-auth", isDirectory: true),
      support.appendingPathComponent("sign_ins", isDirectory: true),
      support.appendingPathComponent("open_models", isDirectory: true),
      documents.appendingPathComponent("flutterclaw/browser_profiles", isDirectory: true),
    ]
    for folder in linked {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    keepLinksOutOfBackups(support: support, documents: documents)
    for folder in linked {
      let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
      XCTAssertEqual(values.isExcludedFromBackup, true, folder.lastPathComponent)
    }
    // A phone without any of it gets no directories for it.
    let none = root.appendingPathComponent("none", isDirectory: true)
    keepLinksOutOfBackups(support: none, documents: none)
    XCTAssertFalse(FileManager.default.fileExists(atPath: none.path))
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
