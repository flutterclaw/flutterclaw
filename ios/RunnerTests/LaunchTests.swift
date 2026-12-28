import XCTest

@testable import fc_native

final class LaunchTests: XCTestCase {
  private var root = URL(fileURLWithPath: "/")

  override func setUpWithError() throws {
    try super.setUpWithError()
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("launch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: root)
    super.tearDown()
  }

  func testOwnLinksKeepEverythingOnTheirWay() {
    let links = [
      OpenLink(.ask), OpenLink(.talk, agentId: "a/1 & b"), OpenLink(.chat(nil)),
      OpenLink(.chat("c 1"), agentId: "a"), OpenLink(.inbox(nil)), OpenLink(.inbox("i")),
      OpenLink(.routine("r")), OpenLink(.run(id: "x", payload: "{\"a\":\"b=c&d\"}")),
    ]
    for link in links { XCTAssertEqual(OpenLink(url: link.url(key: "k"), key: "k"), link) }
  }

  /// Any web page can open the URL scheme.
  func testLinksOfOthersAreOnlyLinks() throws {
    let url = OpenLink(.talk).url(key: "guess")
    for key in [nil, "", "secret"] {
      XCTAssertEqual(
        LaunchReader.read(url: url, key: key),
        .launch(NativeLaunch(kind: .link, uri: url.absoluteString, files: [])))
    }
    let plain = try XCTUnwrap(URL(string: "flutterclaw://open/talk"))
    XCTAssertNil(OpenLink(url: plain, key: "secret"))
    XCTAssertNil(OpenLink(url: plain, key: ""))
  }

  /// The letters of a code count, and so does their size.
  func testCodesOfComputersStayAsTheyAre() throws {
    let code = "oc-pair://eyJ1cmwiOiJ3czovLzE5Mi4xNjguMS4yMyJ9_-Ab"
    XCTAssertEqual(
      LaunchReader.read(url: try XCTUnwrap(URL(string: code)), key: "secret"),
      .launch(NativeLaunch(kind: .link, uri: code, files: [])))
  }

  func testPlacesBecomeLaunches() {
    XCTAssertEqual(
      LaunchReader.read(OpenLink(.routine("r"), agentId: "a")),
      .launch(NativeLaunch(kind: .routine, files: [], agentId: "a", targetId: "r")))
    XCTAssertEqual(
      LaunchReader.read(OpenLink(.run(id: "x", payload: "p"))), .run(id: "x", payload: "p"))
  }

  func testShareArrivesWithItsFilesAndOnlyOnce() throws {
    let inbox = ShareInbox(root: root.appendingPathComponent("shares", isDirectory: true))
    let draft = try inbox.begin()
    try Data("hello".utf8).write(to: draft.appendingPathComponent("0.txt"))
    let target = root.appendingPathComponent("target", isDirectory: true)
    XCTAssertEqual(inbox.takeAll(into: target), [], "A draft is not a share yet")

    let file = ShareTicket.File(name: "Note.txt", mimeType: "text/plain", size: 5, path: "0.txt")
    try inbox.commit(ShareTicket(agentId: "a", text: "t", link: nil, files: [file]), in: draft)
    let tickets = inbox.takeAll(into: target)
    XCTAssertEqual(tickets.count, 1)
    let launch = LaunchReader.read(try XCTUnwrap(tickets.first))
    XCTAssertEqual(launch.kind, .share)
    XCTAssertEqual(launch.text, "t")
    XCTAssertEqual(launch.agentId, "a")
    let path = try XCTUnwrap(launch.files.first?.path)
    XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "hello")
    XCTAssertEqual(inbox.takeAll(into: target), [])
  }

  func testSharesComeOldestFirst() throws {
    let inbox = ShareInbox(root: root)
    for (time, text) in [(1_798_000_001.0, "second"), (1_798_000_000.0, "first")] {
      let draft = try inbox.begin(now: Date(timeIntervalSince1970: time))
      try inbox.commit(ShareTicket(agentId: nil, text: text, link: nil, files: []), in: draft)
    }
    let target = root.appendingPathComponent(".target", isDirectory: true)
    XCTAssertEqual(inbox.takeAll(into: target).map(\.text), ["first", "second"])
  }

  func testOnlyOldDraftsAreRemoved() throws {
    let inbox = ShareInbox(root: root)
    // The last 32 bits of these times in milliseconds differ in their sign.
    for start in [1_796_000_000.0, 1_798_000_000.0] {
      let now = Date(timeIntervalSince1970: start)
      let old = try inbox.begin(now: now.addingTimeInterval(-7_200))
      let fresh = try inbox.begin(now: now.addingTimeInterval(-60))
      inbox.removeAbandonedDrafts(now: now)
      XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
      XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }
  }

  @MainActor
  func testNoLaunchOvertakesOneThatWaits() async throws {
    let events = EventHub<any SystemEvent>()
    let launches = Launches(events: events, inbox: nil)
    launches.open(OpenLink(.chat("1")))
    let early = events.stream()
    launches.open(OpenLink(.chat("2")))
    events.disconnect()
    withExtendedLifetime(early) {}
    XCTAssertEqual(launches.take(isVisible: true)?.targetId, "1")
    var heard = events.stream().makeAsyncIterator()
    launches.open(OpenLink(.chat("3")))
    let second = try await heard.next() as? Launched
    XCTAssertEqual(second?.launch.targetId, "2", "It was not told before the first")
  }

  /// The app can end before Dart is there, and what somebody shared must outlive that.
  @MainActor
  func testAShareStaysInTheInboxUntilDartAsks() async throws {
    let inbox = ShareInbox(root: root)
    func share(_ text: String) throws {
      let ticket = ShareTicket(agentId: nil, text: text, link: nil, files: [])
      try inbox.commit(ticket, in: try inbox.begin())
    }
    try share("first")
    let ended = Launches(events: EventHub(), inbox: inbox)
    ended.collectShares()

    let events = EventHub<any SystemEvent>()
    let launches = Launches(events: events, inbox: inbox)
    var heard = events.stream().makeAsyncIterator()
    XCTAssertNil(launches.take(isVisible: false), "Nobody would see the page")
    XCTAssertEqual(launches.take(isVisible: true)?.text, "first")
    XCTAssertNil(launches.take(isVisible: true))
    try share("second")
    launches.collectShares()
    let second = try await heard.next() as? Launched
    XCTAssertEqual(second?.launch.text, "second")
  }

  func testLinkKeyIsMadeOnce() throws {
    let file = SharedFile<String>("key.json", in: root)
    XCTAssertNil(file.read())
    try LinkKey.create(in: file)
    let key = file.read()
    XCTAssertNotNil(key)
    try LinkKey.create(in: file)
    XCTAssertEqual(file.read(), key)
  }
}
