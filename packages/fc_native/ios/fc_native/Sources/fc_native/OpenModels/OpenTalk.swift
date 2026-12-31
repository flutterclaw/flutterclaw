import Foundation

/// A question to an open model, in the JSON that LiteRT-LM reads.
///
/// It is put together as text, because a dictionary would lose the order of the arguments of a tool,
/// and a small model prefers the first.
struct OpenTalk: Sendable, Equatable {
  /// Everything before `message`.
  let history: String

  /// What the model answers: the last words of the user, or the results of the tools it asked for.
  let message: String
  let tools: String
  let topK: Int
  let topP: Double
  let temperature: Double
  let maxOutputTokens: Int?

  init(_ request: BuiltInRequest, for model: OpenModel) {
    var messages: [String] = []
    if !request.system.isEmpty { messages.append(Self.message("system", Self.text(request.system))) }
    var results: [String] = []
    func addResults() {
      guard !results.isEmpty else { return }
      messages.append(Self.message("tool", results.joined(separator: ",")))
      results = []
    }
    for turn in request.turns {
      if turn.role == .tool {
        results.append(
          "{\"type\":\"tool_response\",\"name\":\(Self.quoted(turn.toolName ?? "")),"
            + "\"response\":\(Self.quoted(turn.text))}")
        continue
      }
      addResults()
      messages.append(
        turn.role == .user
          ? Self.message("user", Self.content(turn))
          : Self.message("assistant", Self.text(turn.text), calls: turn.calls))
    }
    addResults()
    message = messages.popLast() ?? Self.message("user", "")
    history = "[\(messages.joined(separator: ","))]"
    tools =
      "["
      + request.tools.map {
        "{\"type\":\"function\",\"function\":{\"name\":\(Self.quoted($0.name)),"
          + "\"description\":\(Self.quoted($0.purpose)),\"parameters\":\(Self.object($0.parametersJson))}}"
      }.joined(separator: ",") + "]"
    topK = Int(model.topK)
    topP = model.topP
    temperature = request.temperature ?? model.temperature
    maxOutputTokens = request.maxOutputTokens.map(Int.init)
  }

  private static func message(_ role: String, _ content: String, calls: [BuiltInCall] = [])
    -> String
  {
    let asked = calls.map {
      "{\"type\":\"function\",\"id\":\(quoted($0.id)),\"function\":{\"name\":\(quoted($0.name)),"
        + "\"arguments\":\(object($0.argumentsJson))}}"
    }
    let ending = asked.isEmpty ? "" : ",\"tool_calls\":[\(asked.joined(separator: ","))]"
    return "{\"role\":\"\(role)\",\"content\":[\(content)]\(ending)}"
  }

  /// The pictures go first, as the models were taught.
  private static func content(_ turn: BuiltInTurn) -> String {
    (turn.images.map { "{\"type\":\"image\",\"path\":\(quoted($0))}" } + [text(turn.text)])
      .filter { !$0.isEmpty }
      .joined(separator: ",")
  }

  private static func text(_ text: String) -> String {
    text.isEmpty ? "" : "{\"type\":\"text\",\"text\":\(quoted(text))}"
  }

  private static func quoted(_ text: String) -> String {
    // A text can always be encoded.
    (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
  }

  /// `json` itself, unless a model wrote something else than an object.
  private static func object(_ json: String) -> String {
    let value = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return value is [String: Any] ? json : "{}"
  }
}

/// A piece of an answer.
struct OpenPiece {
  var text = ""
  var calls: [BuiltInCall] = []

  init(_ json: String) {
    guard
      let message = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    else { return }
    // What the model only thinks comes in `channels`, and is nobody's business.
    for part in message["content"] as? [[String: Any]] ?? [] {
      text += part["text"] as? String ?? ""
    }
    for call in message["tool_calls"] as? [[String: Any]] ?? [] {
      guard let function = call["function"] as? [String: Any],
        let name = function["name"] as? String
      else { continue }
      calls.append(
        BuiltInCall(
          id: call["id"] as? String ?? "", name: name,
          argumentsJson: Self.arguments(function["arguments"])))
    }
  }

  private static func arguments(_ value: Any?) -> String {
    if let text = value as? String { return text }
    guard let value, JSONSerialization.isValidJSONObject(value),
      let data = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
    else { return "{}" }
    return String(decoding: data, as: UTF8.self)
  }
}
