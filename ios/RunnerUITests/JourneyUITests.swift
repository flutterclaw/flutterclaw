import XCTest

/// Walks through a journey of test/devices. scripts/ci/ios-devices.sh says which one: `xcodebuild`
/// hands variables that begin with `TEST_RUNNER_` to the tests, and a simulator can read and write
/// the files of the computer.
@MainActor
final class JourneyUITests: XCTestCase {
  func testJourney() throws {
    let environment = ProcessInfo.processInfo.environment
    guard let path = environment["JOURNEY"], let output = environment["JOURNEY_OUTPUT"] else {
      throw XCTSkip("Only scripts/ci/ios-devices.sh has a journey")
    }
    let directory = URL(fileURLWithPath: output)
    let traits = Set((environment["JOURNEY_TRAITS"] ?? "ios phone").components(separatedBy: " "))
    let only = environment["JOURNEY_CHAPTERS"].map { Set($0.components(separatedBy: ",")) }
    let walker = Walker(
      output: directory, companion: environment["JOURNEY_COMPANION"].flatMap(URL.init))
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var log = ""
    var failures: [String] = []
    // One chapter does not need what another one has done, so that one push tells everything.
    for chapter in JourneyChapter.read(text, traits: traits)
    where only?.contains(chapter.name) ?? true {
      log += "\(chapter.name)\n"
      for step in chapter.steps {
        let time = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
        do {
          try walker.take(step)
          log += "  \(time) \(step)\(walker.remark.map { " (\($0))" } ?? "")\n"
        } catch {
          log += "  \(time) \(step) FAILED: \(error)\n"
          failures.append("\(chapter.name), \(step): \(error)")
          let name = "failed-\(chapter.name)".replacingOccurrences(of: " ", with: "-")
          try? walker.shoot(name)
          break
        }
        try log.write(
          to: directory.appendingPathComponent("journey.log"), atomically: true, encoding: .utf8)
      }
    }
    try log.write(
      to: directory.appendingPathComponent("journey.log"), atomically: true, encoding: .utf8)
    XCTAssert(failures.isEmpty, failures.joined(separator: "\n"))
  }
}
