import XCTest

@testable import fc_native

/// Open models without an engine: no simulator has the graphics chip they need.
final class OpenModelsTests: XCTestCase {
  private final class Engine: OpenEngine {
    let answers: @Sendable (StopFlag, (String) -> Void) throws -> OpenAnswer

    init(_ answers: @escaping @Sendable (StopFlag, (String) -> Void) throws -> OpenAnswer) {
      self.answers = answers
    }

    func answer(_ talk: OpenTalk, stop: StopFlag, say: @escaping @Sendable (String) -> Void) throws
      -> OpenAnswer
    {
      try answers(stop, say)
    }
  }

  private final class Loads: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []

    func add(_ path: String) {
      lock.lock()
      defer { lock.unlock() }
      paths.append(path)
    }

    var all: [String] {
      lock.lock()
      defer { lock.unlock() }
      return paths
    }
  }

  private func model(_ path: String = "a") -> OpenModel {
    OpenModel(
      path: path, cacheDirectory: "c", seesImages: false, contextWindow: 4096, looksAhead: false,
      topK: 20, topP: 0.8, temperature: 0.7)
  }

  private func question(
    system: String = "", turns: [BuiltInTurn] = [], tools: [BuiltInTool] = []
  ) -> BuiltInRequest {
    BuiltInRequest(id: "a", system: system, turns: turns, tools: tools)
  }

  func testQuestionInTheWordsOfTheEngine() throws {
    let call = BuiltInCall(id: "1", name: "notify", argumentsJson: "{\"b\":1,\"a\":2}")
    let request = question(
      system: "Be \"kind\".",
      turns: [
        BuiltInTurn(role: .user, text: "Tea?", calls: [], images: []),
        BuiltInTurn(role: .assistant, text: "", calls: [call, call], images: []),
        BuiltInTurn(role: .tool, text: "done", calls: [], callId: "1", toolName: "notify", images: []),
        BuiltInTurn(role: .tool, text: "too", calls: [], callId: "1", toolName: "notify", images: []),
      ],
      tools: [
        BuiltInTool(
          name: "notify", purpose: "Tells",
          parametersJson: "{\"type\":\"object\",\"properties\":{\"at\":{},\"a\":{}}}")
      ])
    let talk = OpenTalk(request, for: model())
    let asked =
      "{\"type\":\"function\",\"id\":\"1\",\"function\":{\"name\":\"notify\",\"arguments\":{\"b\":1,\"a\":2}}}"
    XCTAssertEqual(
      talk.history,
      "[{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"Be \\\"kind\\\".\"}]},"
        + "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Tea?\"}]},"
        + "{\"role\":\"assistant\",\"content\":[],\"tool_calls\":[\(asked),\(asked)]}]")
    XCTAssertEqual(
      talk.message,
      "{\"role\":\"tool\",\"content\":["
        + "{\"type\":\"tool_response\",\"name\":\"notify\",\"response\":\"done\"},"
        + "{\"type\":\"tool_response\",\"name\":\"notify\",\"response\":\"too\"}]}")
    // The order of the arguments is kept.
    XCTAssertEqual(
      talk.tools,
      "[{\"type\":\"function\",\"function\":{\"name\":\"notify\",\"description\":\"Tells\","
        + "\"parameters\":{\"type\":\"object\",\"properties\":{\"at\":{},\"a\":{}}}}}]")
    XCTAssertEqual(talk.temperature, 0.7)
  }

  func testPieceOfAnAnswer() {
    let piece = OpenPiece(
      """
      {"role":"assistant","content":[{"type":"text","text":"Hi"}],"channels":{"thought":"hm"},
       "tool_calls":[{"type":"function","function":{"name":"notify","arguments":{"n":1}}}]}
      """)
    XCTAssertEqual(piece.text, "Hi")
    XCTAssertEqual(piece.calls.map(\.name), ["notify"])
    XCTAssertEqual(piece.calls.first?.argumentsJson, "{\"n\":1}")
    XCTAssertEqual(OpenPiece("broken").text, "")
  }

  @MainActor
  func testModelStaysInMemoryUntilAnotherIsAsked() async throws {
    let loads = Loads()
    let models = OpenModels(load: { model in
      loads.add(model.path)
      return Engine { _, say in
        say("Hi")
        say(" there")
        return OpenAnswer(inputTokens: 3, outputTokens: 2)
      }
    })
    var said: [String] = []
    let end = try await models.answer(question(), model()) { said.append($0) }
    XCTAssertEqual(said, ["Hi", " there"])
    XCTAssertEqual(end.inputTokens, 3)
    XCTAssertNotNil(end.speed)
    _ = try await models.answer(question(), model()) { _ in }
    _ = try await models.answer(question(), model("b")) { _ in }
    await models.close()
    _ = try await models.answer(question(), model("b")) { _ in }
    XCTAssertEqual(loads.all, ["a", "b", "b"])
  }

  @MainActor
  func testLeavesTheMemoryAfterAWhile() async throws {
    final class Gone: OpenEngine {
      let expectation: XCTestExpectation
      init(_ expectation: XCTestExpectation) { self.expectation = expectation }
      deinit { expectation.fulfill() }
      func answer(_ talk: OpenTalk, stop: StopFlag, say: @escaping @Sendable (String) -> Void)
        throws -> OpenAnswer
      { OpenAnswer() }
    }
    let gone = expectation(description: "The model is gone")
    let models = OpenModels(load: { _ in Gone(gone) }, patience: 0)
    _ = try await models.answer(question(), model()) { _ in }
    await fulfillment(of: [gone], timeout: 10)
  }

  @MainActor
  func testNothingRunsInTheBackground() async throws {
    let models = OpenModels(load: { _ in
      Engine { stop, _ in
        while !stop.isRaised { Thread.sleep(forTimeInterval: 0.01) }
        throw CancellationError()
      }
    })
    models.didEnterBackground()
    await assertFails(models, .background)
    models.willEnterForeground()
    let leaves = Task { @MainActor in models.didEnterBackground() }
    await assertFails(models, .background)
    await leaves.value
  }

  @MainActor
  func testPhoneThatCannotRunThem() async throws {
    let models = OpenModels(load: nil)
    XCTAssertFalse(models.ability().isPossible)
    XCTAssertGreaterThan(models.ability().memoryBytes, 0)
    await assertFails(models, .unavailable)
  }

  @MainActor
  private func assertFails(
    _ models: OpenModels, _ failure: BuiltInFailure, line: UInt = #line
  ) async {
    do {
      _ = try await models.answer(question(), model()) { _ in }
      XCTFail("It answered", line: line)
    } catch {
      XCTAssertEqual((error as? BuiltInTrouble)?.failure, failure, line: line)
    }
  }
}
