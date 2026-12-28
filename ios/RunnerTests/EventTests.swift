import XCTest

@testable import fc_native

/// Events reach Dart once and in order, whenever it starts to listen.
final class EventTests: XCTestCase {
  private var folder = URL(fileURLWithPath: "/")

  override func setUp() {
    super.setUp()
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("events-\(UUID().uuidString)", isDirectory: true)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: folder)
    super.tearDown()
  }

  @MainActor
  func testWaitingEventsAreDeliveredOnce() async throws {
    let hub = EventHub<Int>()
    hub.send(1)
    hub.send(2)

    var first = hub.stream().makeAsyncIterator()
    hub.send(3)
    let one = try await first.next()
    let two = try await first.next()
    let three = try await first.next()
    XCTAssertEqual([one, two, three], [1, 2, 3])

    // Dart was restarted: nothing of the above may come again.
    var second = hub.stream().makeAsyncIterator()
    hub.send(4)
    let four = try await second.next()
    XCTAssertEqual(four, 4)
    let end = try await first.next()
    XCTAssertNil(end, "The listener before is told that it is over")
  }

  @MainActor
  func testOnlyTheLatestEventsAreKeptWhileNobodyListens() async throws {
    let hub = EventHub<Int>()
    for number in 0..<250 { hub.send(number) }
    var events = hub.stream().makeAsyncIterator()
    let first = try await events.next()
    XCTAssertEqual(first, 50)
  }

  @MainActor
  func testListeningIsReported() {
    let hub = EventHub<Int>()
    var states: [Bool] = []
    hub.onListening = { states.append($0) }
    let stream = hub.stream()
    XCTAssertTrue(hub.isListening)
    hub.disconnect()
    hub.disconnect()
    XCTAssertFalse(hub.isListening)
    XCTAssertEqual(states, [true, false])
    withExtendedLifetime(stream) {}
  }

  @MainActor
  func testJournalSurvivesTheProcess() {
    let answer = NoticeRecord(kind: .pressed, id: "a", buttonId: "allow", text: "yes", payload: "p")
    let opened = NoticeRecord(kind: .opened, id: "b")
    let before = EventJournal<NoticeRecord>(folder: folder)
    let first = before.append { _ in answer }
    let second = before.append { _ in opened }

    let after = EventJournal<NoticeRecord>(folder: folder)
    XCTAssertEqual(after.entries().map(\.record), [answer, opened])
    after.remove(first.name)
    XCTAssertEqual(before.entries().map(\.name), [second.name])
    after.remove(first.name)
    after.remove("../\(folder.lastPathComponent)/\(second.name)")
    XCTAssertEqual(before.entries().count, 1)
  }

  @MainActor
  func testJournalKeepsTheOrderOverTime() {
    let journal = EventJournal<NoticeRecord>(folder: folder)
    let records = (0..<4).map { NoticeRecord(kind: .opened, id: "\($0)") }
    for record in records {
      _ = journal.append { _ in record }
      Thread.sleep(forTimeInterval: 0.003)
    }
    XCTAssertEqual(journal.entries().map(\.record), records)
  }

  @MainActor
  func testUnreadableRecordDoesNotHoldUpTheOthers() throws {
    let journal = EventJournal<NoticeRecord>(folder: folder)
    let kept = NoticeRecord(kind: .hidden, id: "run")
    let entry = journal.append { _ in kept }
    try Data("{".utf8).write(to: folder.appendingPathComponent("000000000000000-000000.json"))
    XCTAssertEqual(journal.entries().map(\.record), [kept])
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: folder.path), [entry.name])
  }

  /// Before the phone is unlocked for the first time nothing can be read.
  @MainActor
  func testRecordThatCannotBeReadNowIsKept() throws {
    let journal = EventJournal<NoticeRecord>(folder: folder)
    let entry = journal.append { _ in NoticeRecord(kind: .hidden, id: "run") }
    let locked = "000000000000000-000000.json"
    // A folder cannot be read as a file either.
    try FileManager.default.createDirectory(
      at: folder.appendingPathComponent(locked), withIntermediateDirectories: false)
    XCTAssertEqual(journal.entries().map(\.name), [entry.name])
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
      [locked, entry.name].sorted())
  }

  @MainActor
  func testPressIsGivenAgainUntilItIsConfirmed() async throws {
    /// What the next process hears first.
    func next() async throws -> (NoticeEvents, NoticePressed?) {
      let events = NoticeEvents(journal: EventJournal(folder: folder))
      var received = events.stream().makeAsyncIterator()
      events.send(NoticeRecord(kind: .opened, id: "end"))
      return (events, try await received.next() as? NoticePressed)
    }

    let early = NoticeEvents(journal: EventJournal(folder: folder))
    early.send(NoticeRecord(kind: .pressed, id: "n", buttonId: "allow"))
    let first = try await next().1
    XCTAssertEqual(first?.id, "n")
    let (events, second) = try await next()
    XCTAssertEqual(second?.receipt, first?.receipt)
    events.confirm(try XCTUnwrap(second?.receipt))
    let third = try await next().1
    XCTAssertNil(third)

    // Something that ends the app each time must not do so for ever.
    early.send(NoticeRecord(kind: .pressed, id: "bad", buttonId: "allow"))
    for _ in 0..<3 {
      let again = try await next().1
      XCTAssertEqual(again?.id, "bad")
    }
    let last = try await next().1
    XCTAssertNil(last)
  }

  @MainActor
  func testAnswerGivenBeforeDartRunsComesFirst() async throws {
    let events = NoticeEvents(journal: EventJournal(folder: folder))
    events.send(NoticeRecord(kind: .pressed, id: "early", buttonId: "allow"))
    var received = events.stream().makeAsyncIterator()
    events.send(NoticeRecord(kind: .opened, id: "late"))

    let early = try await received.next() as? NoticePressed
    let late = try await received.next() as? NoticeOpened
    XCTAssertEqual(early?.id, "early")
    XCTAssertEqual(early?.buttonId, "allow")
    XCTAssertEqual(late?.id, "late")
  }
}
