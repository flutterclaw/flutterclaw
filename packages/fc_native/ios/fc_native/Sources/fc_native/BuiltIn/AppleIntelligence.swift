#if canImport(FoundationModels)
  import Foundation
  import FoundationModels

  /// The model of Apple Intelligence. It works on the phone alone.
  @available(iOS 26.0, *)
  @MainActor
  final class AppleIntelligence: BuiltInModel {
    private let model = SystemLanguageModel.default

    func status() -> BuiltInStatus {
      let readiness: BuiltInReadiness
      switch model.availability {
      case .available: readiness = .ready
      case .unavailable(.appleIntelligenceNotEnabled): readiness = .off
      case .unavailable(.modelNotReady): readiness = .loading
      case .unavailable: readiness = .none
      }
      return BuiltInStatus(readiness: readiness, contextWindow: contextWindow, takesTools: true)
    }

    private var contextWindow: Int64 {
      #if compiler(>=6.3)
        return Int64(model.contextSize)
      #else
        return 4096
      #endif
    }

    func answer(_ request: BuiltInRequest, say: @MainActor (String) -> Void) async throws
      -> BuiltInAnswered
    {
      let basket = CallBasket()
      // One that cannot be described is left out: the others still work.
      let tools = request.tools.compactMap { tool in
        (try? AppleSchema.of(tool)).map {
          HandedTool(name: tool.name, description: tool.purpose, parameters: $0, basket: basket)
        }
      }
      let before = AppleTranscript(request, tools: tools)
      let session = LanguageModelSession(
        model: model, tools: tools, transcript: Transcript(entries: before.entries))
      var options = GenerationOptions()
      // There is no limit for the length: the framework would cut the answer without telling.
      options.temperature = request.temperature
      var said = ""
      do {
        for try await piece in session.streamResponse(to: before.prompt, options: options) {
          // Each one is the whole text so far.
          let text = piece.content
          guard text.count > said.count else { continue }
          say(String(text.dropFirst(said.count)))
          said = text
        }
      } catch let error as LanguageModelSession.ToolCallError where error.underlyingError is Handed {
        let calls = asked(in: session.transcript, after: before.entries.count)
        return BuiltInAnswered(
          id: request.id, calls: calls.isEmpty ? await basket.calls : calls, isCut: false)
      } catch let error where !(error is CancellationError) {
        let trouble = AppleTrouble.of(error)
        // The window was full in the middle of the answer.
        guard trouble.failure == .tooLong, !said.isEmpty else { throw trouble }
        return BuiltInAnswered(id: request.id, calls: [], isCut: true)
      }
      return BuiltInAnswered(id: request.id, calls: [], isCut: false)
    }

    /// All calls the model has made at once. The framework may have begun with the first one only.
    private func asked(in transcript: Transcript, after count: Int) -> [BuiltInCall] {
      transcript.dropFirst(count).flatMap { entry -> [BuiltInCall] in
        guard case .toolCalls(let calls) = entry else { return [] }
        return calls.map {
          BuiltInCall(id: $0.id, name: $0.toolName, argumentsJson: $0.arguments.jsonString)
        }
      }
    }
  }

  /// Ends the answer of the model, because the runtime runs the tool and not the framework.
  private struct Handed: Error {}

  /// The calls of one answer.
  private actor CallBasket {
    private(set) var calls: [BuiltInCall] = []

    func add(_ call: BuiltInCall) { calls.append(call) }
  }

  /// A tool of an agent, which is not run here. Whether it may run at all is up to the runtime.
  @available(iOS 26.0, *)
  private struct HandedTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    let basket: CallBasket

    func call(arguments: GeneratedContent) async throws -> String {
      await basket.add(BuiltInCall(id: "", name: name, argumentsJson: arguments.jsonString))
      throw Handed()
    }
  }
#endif
