import XCTest

@testable import fc_native

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// A model of the system that says what a test wants.
final class BuiltInTests: XCTestCase {
  @MainActor
  private final class Model: BuiltInModel {
    var says: [String] = []
    var trouble: (any Error)?
    /// Keeps the answer open until it is called off.
    var isEndless = false
    private(set) var stopped: XCTestExpectation?

    func waitForStop(_ expectation: XCTestExpectation) { stopped = expectation }

    func status() -> BuiltInStatus {
      BuiltInStatus(readiness: .ready, contextWindow: 4096, takesTools: true)
    }

    func answer(_ request: BuiltInRequest, say: @MainActor (String) -> Void) async throws
      -> BuiltInAnswered
    {
      for text in says { say(text) }
      if isEndless {
        do {
          try await Task.sleep(nanoseconds: 60_000_000_000)
        } catch {
          stopped?.fulfill()
          throw error
        }
      }
      if let trouble { throw trouble }
      return BuiltInAnswered(id: request.id, calls: [], isCut: false)
    }
  }

  private func question(_ turns: [BuiltInTurn] = [], tools: [BuiltInTool] = []) -> BuiltInRequest {
    BuiltInRequest(id: "a", system: "Be kind.", turns: turns, tools: tools)
  }

  @MainActor
  func testAnswerComesInPiecesAndEnds() async throws {
    let model = Model()
    model.says = ["Hi", " there"]
    let builtIn = BuiltIn { model }
    var heard = builtIn.events.stream().makeAsyncIterator()
    builtIn.answer(question())
    let first = try await heard.next() as? BuiltInText
    XCTAssertEqual(first?.text, "Hi")
    let second = try await heard.next() as? BuiltInText
    XCTAssertEqual(second?.text, " there")
    let end = try await heard.next() as? BuiltInAnswered
    XCTAssertEqual(end?.id, "a")
  }

  @MainActor
  func testFailureKeepsItsReason() async throws {
    let model = Model()
    model.trouble = BuiltInTrouble(failure: .tooLong, message: "x", retryAfter: 2)
    let builtIn = BuiltIn { model }
    var heard = builtIn.events.stream().makeAsyncIterator()
    builtIn.answer(question())
    let failed = try await heard.next() as? BuiltInFailed
    XCTAssertEqual(failed?.failure, .tooLong)
    XCTAssertEqual(failed?.retryAfterMs, 2000)
  }

  @MainActor
  func testPhoneWithoutModel() async throws {
    let builtIn = BuiltIn { nil }
    XCTAssertEqual(builtIn.status().readiness, BuiltInReadiness.none)
    var heard = builtIn.events.stream().makeAsyncIterator()
    builtIn.answer(question())
    let failed = try await heard.next() as? BuiltInFailed
    XCTAssertEqual(failed?.failure, .unavailable)
  }

  @MainActor
  func testNobodyHearsOfAnAnswerThatWasCalledOff() async throws {
    let model = Model()
    model.isEndless = true
    model.says = ["Hi"]
    let stopped = expectation(description: "stopped")
    model.waitForStop(stopped)
    let builtIn = BuiltIn { model }
    var heard = builtIn.events.stream().makeAsyncIterator()
    builtIn.answer(question())
    _ = try await heard.next()
    builtIn.cancel("a")
    await fulfillment(of: [stopped], timeout: 10)
    model.isEndless = false
    model.says = ["Next"]
    builtIn.answer(question())
    let next = try await heard.next() as? BuiltInText
    XCTAssertEqual(next?.text, "Next")
  }

  #if canImport(FoundationModels)
    private let notify = BuiltInTool(
      name: "notify", purpose: "Reminds the user",
      parametersJson: """
        {"type":"object","properties":{"title":{"type":"string"},"kind":{"enum":["a","b"]},
        "in_minutes":{"type":["integer","null"],"description":"From now"},
        "days":{"type":"array","items":{"type":"object","properties":{"day":{"type":"integer"}}}},
        "more":{"type":"object","properties":{"kind":{"enum":["a","c"]}}}},"required":["title"]}
        """)

    func testToolIsDescribed() throws {
      guard #available(iOS 26.0, *) else { throw XCTSkip("No model before iOS 26") }
      let schema = "\(try AppleSchema.of(notify).debugDescription)"
      for word in ["title", "in_minutes", "days"] { XCTAssertTrue(schema.contains(word), word) }
    }

    func testChatIsToldInOrder() throws {
      guard #available(iOS 26.0, *) else { throw XCTSkip("No model before iOS 26") }
      let call = BuiltInCall(id: "c", name: "notify", argumentsJson: #"{"title":"Tea"}"#)
      let said = AppleTranscript(
        question([
          BuiltInTurn(role: .user, text: "Remind me", calls: [], images: []),
          BuiltInTurn(role: .assistant, text: "", calls: [call], images: []),
          BuiltInTurn(role: .tool, text: "done", calls: [], callId: "c", toolName: "notify", images: []),
        ]), tools: [])
      XCTAssertEqual(said.prompt, AppleTranscript.goOn)
      XCTAssertEqual(said.entries.count, 4)
      guard case .toolCalls(let calls) = said.entries[2], case .toolOutput(let output) = said.entries[3]
      else { return XCTFail("\(said.entries)") }
      XCTAssertEqual(calls.first?.toolName, "notify")
      XCTAssertEqual(output.id, calls.first?.id)

      let asked = AppleTranscript(
        question([BuiltInTurn(role: .user, text: "Hello", calls: [], images: [])]), tools: [])
      XCTAssertEqual(asked.prompt, "Hello")
      XCTAssertEqual(asked.entries.count, 1)
    }

    @MainActor
    func testSystemTellsItsState() throws {
      guard #available(iOS 26.0, *) else { throw XCTSkip("No model before iOS 26") }
      XCTAssertGreaterThanOrEqual(AppleIntelligence().status().contextWindow, 4096)
    }
  #endif
}
