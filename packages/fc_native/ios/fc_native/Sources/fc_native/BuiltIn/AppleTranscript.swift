#if canImport(FoundationModels)
  import Foundation
  import FoundationModels

  /// What was said so far, in the words of the framework.
  @available(iOS 26.0, *)
  struct AppleTranscript {
    /// Everything before `prompt`.
    let entries: [Transcript.Entry]
    let prompt: String

    /// A session only answers to somebody who says something, so after the results of tools the model
    /// is asked to go on.
    static let goOn = "Go on with my request, using the results above."

    init(_ request: BuiltInRequest, tools: [any Tool]) {
      var entries: [Transcript.Entry] = []
      if !request.system.isEmpty || !tools.isEmpty {
        entries.append(
          .instructions(
            Transcript.Instructions(
              segments: Self.text(request.system),
              toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) })))
      }
      var turns = request.turns[...]
      if let last = turns.last, last.role == .user {
        prompt = last.text
        turns.removeLast()
      } else {
        prompt = Self.goOn
      }
      for turn in turns { entries += Self.entries(turn) }
      self.entries = entries
    }

    private static func entries(_ turn: BuiltInTurn) -> [Transcript.Entry] {
      switch turn.role {
      case .user:
        return [.prompt(Transcript.Prompt(segments: text(turn.text)))]
      case .tool:
        return [
          .toolOutput(
            Transcript.ToolOutput(
              id: turn.callId ?? "", toolName: turn.toolName ?? "", segments: text(turn.text)))
        ]
      case .assistant:
        var entries: [Transcript.Entry] = []
        if !turn.text.isEmpty {
          entries.append(.response(Transcript.Response(assetIDs: [], segments: text(turn.text))))
        }
        let calls = turn.calls.compactMap { call -> Transcript.ToolCall? in
          guard let arguments = try? GeneratedContent(json: call.argumentsJson) else { return nil }
          return Transcript.ToolCall(id: call.id, toolName: call.name, arguments: arguments)
        }
        if !calls.isEmpty { entries.append(.toolCalls(Transcript.ToolCalls(calls))) }
        return entries
      }
    }

    private static func text(_ text: String) -> [Transcript.Segment] {
      text.isEmpty ? [] : [.text(Transcript.TextSegment(content: text))]
    }
  }
#endif
