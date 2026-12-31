import Foundation

/// A model that is in memory. It is made, used and thrown away on one queue.
protocol OpenEngine: AnyObject {
  /// Hands over each new piece of text, and returns when the answer is complete.
  func answer(_ talk: OpenTalk, stop: StopFlag, say: @escaping @Sendable (String) -> Void) throws
    -> OpenAnswer
}

struct OpenAnswer: Sendable {
  var calls: [BuiltInCall] = []
  var isCut = false
  var inputTokens = 0
  var outputTokens = 0
  var first: TimeInterval = 0
  var readPerSecond = 0.0
  var writtenPerSecond = 0.0
}

/// Somebody does not want the answer any more. Raised and read on any thread.
final class StopFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var raised = false

  var isRaised: Bool {
    lock.lock()
    defer { lock.unlock() }
    return raised
  }

  func raise() {
    lock.lock()
    defer { lock.unlock() }
    raised = true
  }
}

/// Runs the open models that the user has downloaded, one at a time and one question after the other.
///
/// A model takes gigabytes, so it leaves the memory some minutes after its last answer, when the
/// phone needs the room, and when the app leaves the screen: iOS lets no app calculate on the graphics
/// chip from there.
@MainActor
final class OpenModels {
  typealias Load = @Sendable (OpenModel) throws -> any OpenEngine

  /// Null where nothing can run them.
  private let load: Load?
  private let patience: TimeInterval
  private let shelf = Shelf()
  private var stops: [ObjectIdentifier: StopFlag] = [:]
  private var leaving: Task<Void, Never>?
  private var isInBackground: Bool

  init(
    load: Load? = OpenModels.loader, patience: TimeInterval = 180, isInBackground: Bool = false
  ) {
    self.load = load
    self.patience = patience
    self.isInBackground = isInBackground
  }

  nonisolated static var loader: Load? {
    #if canImport(CLiteRTLM) && !targetEnvironment(simulator)
      return { try LiteRtEngine($0) }
    #else
      return nil
    #endif
  }

  func ability() -> OpenModelAbility {
    OpenModelAbility(
      isPossible: load != nil, memoryBytes: Int64(ProcessInfo.processInfo.physicalMemory))
  }

  func answer(_ request: BuiltInRequest, _ model: OpenModel, say: @MainActor (String) -> Void)
    async throws -> BuiltInAnswered
  {
    guard let load else {
      throw BuiltInTrouble(failure: .unavailable, message: "Nothing here runs open models")
    }
    guard !isInBackground else { throw Self.away }
    leaving?.cancel()
    let stop = StopFlag()
    stops[ObjectIdentifier(stop)] = stop
    defer {
      stops[ObjectIdentifier(stop)] = nil
      if stops.isEmpty { leaveLater() }
    }
    let talk = OpenTalk(request, for: model)
    let (pieces, out) = AsyncStream<String>.makeStream()
    let shelf = shelf
    let work = Task {
      await withCheckedContinuation {
        (waiting: CheckedContinuation<Result<Shelf.Answered, any Error>, Never>) in
        shelf.queue.async {
          waiting.resume(
            returning: Result {
              try shelf.answer(talk, with: model, load: load, stop: stop) { out.yield($0) }
            })
          out.finish()
        }
      }
    }
    let result = await withTaskCancellationHandler {
      for await piece in pieces { say(piece) }
      return await work.value
    } onCancel: {
      stop.raise()
    }
    switch result {
    case .success(let answered) where !stop.isRaised:
      let answer = answered.answer
      return BuiltInAnswered(
        id: request.id, calls: answer.calls, isCut: answer.isCut,
        inputTokens: Int64(answer.inputTokens), outputTokens: Int64(answer.outputTokens),
        speed: OpenModelSpeed(
          loadMs: Int64(answered.loading * 1000), firstMs: Int64(answer.first * 1000),
          readPerSecond: answer.readPerSecond, writtenPerSecond: answer.writtenPerSecond))
    case .failure(let error) where !isInBackground && !stop.isRaised:
      throw error
    default:
      // iOS took the graphics chip away, or somebody deletes the model.
      throw isInBackground
        ? Self.away : BuiltInTrouble(failure: .unavailable, message: "It was called off")
    }
  }

  private static let away = BuiltInTrouble(
    failure: .background, message: "The app is not on the screen")

  /// Returns when nothing of the model is in memory.
  func close() async {
    leaving?.cancel()
    for stop in stops.values { stop.raise() }
    let shelf = shelf
    await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
      shelf.queue.async {
        shelf.clear()
        waiting.resume()
      }
    }
  }

  func didEnterBackground() {
    isInBackground = true
    Task { await close() }
  }

  func willEnterForeground() { isInBackground = false }

  func memoryLow() {
    guard stops.isEmpty else { return }
    Task { await close() }
  }

  private func leaveLater() {
    leaving?.cancel()
    let patience = patience
    leaving = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
      guard !Task.isCancelled, let self, self.stops.isEmpty else { return }
      self.leaving = nil
      await self.close()
    }
  }
}

/// The model that is in memory. Only used on its queue.
private final class Shelf: @unchecked Sendable {
  typealias Answered = (answer: OpenAnswer, loading: TimeInterval)

  let queue = DispatchQueue(label: "ai.flutterclaw.openmodels", qos: .userInitiated)
  private var engine: (any OpenEngine)?
  private var model: OpenModel?

  func answer(
    _ talk: OpenTalk, with model: OpenModel, load: OpenModels.Load, stop: StopFlag,
    say: @escaping @Sendable (String) -> Void
  ) throws -> Answered {
    guard !stop.isRaised else { throw CancellationError() }
    var loading: TimeInterval = 0
    if engine == nil || self.model?.path != model.path {
      clear()
      let start = ProcessInfo.processInfo.systemUptime
      engine = try load(model)
      self.model = model
      loading = ProcessInfo.processInfo.systemUptime - start
    }
    do {
      return (try engine!.answer(talk, stop: stop, say: say), loading)
    } catch let trouble as BuiltInTrouble where trouble.failure == .tooLong {
      throw trouble
    } catch {
      // Whatever it was, a new start is more likely to help than what is left.
      if !stop.isRaised { clear() }
      throw error
    }
  }

  func clear() {
    engine = nil
    model = nil
  }
}
