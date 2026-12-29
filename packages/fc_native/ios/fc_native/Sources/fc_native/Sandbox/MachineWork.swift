import Foundation

/// How a command ended.
struct MachineExit: Sendable, Equatable {
  static let timedOut: Int32 = 124
  static let notExecutable: Int32 = 126
  static let notFound: Int32 = 127
  static let cancelled: Int32 = 130

  var code: Int32
  var output = Data()
  var wasTruncated = false
}

/// What the machine is asked to do. It has an output, an input and an end, whatever it is.
struct MachineOrder {
  enum What {
    case run(MachineCommand)
    case install(archive: URL, version: String, packages: [String])
  }

  let id: String
  let what: What
  var input: Data?

  /// The input stays open until somebody closes it.
  var keepsInputOpen = false
  var limitSeconds: Double
  var mostOutput = 64 << 10
  var onOutput: ((Data) -> Void)?

  var owner: String? {
    if case .run(let command) = what { return command.owner }
    return nil
  }
}

/// One order on its way through `MachineRoom`.
@MainActor
final class MachineWork {
  enum Input {
    case bytes(Data)
    case end
  }

  let order: MachineOrder
  let answer: CheckedContinuation<MachineExit, any Error>

  /// What the machine calls it, once it has it.
  var machineId: UInt32?

  /// The code that it gets however it ends, after a cancellation or a timeout.
  var forced: Int32?
  var tail: OutputTail

  /// What the machine has not taken yet.
  var input: [Input] = []
  var limit: Task<Void, Never>?
  var feeding: Task<Void, Never>?

  init(_ order: MachineOrder, answer: CheckedContinuation<MachineExit, any Error>) {
    self.order = order
    self.answer = answer
    tail = OutputTail(limit: order.mostOutput)
    if let bytes = order.input { add(bytes) }
    if !order.keepsInputOpen { input.append(.end) }
  }

  /// In pieces, because the machine refuses what is larger than its buffer.
  func add(_ bytes: Data) {
    let size = 1 << 16
    var rest = bytes[...]
    while !rest.isEmpty {
      input.append(.bytes(Data(rest.prefix(size))))
      rest = rest.dropFirst(size)
    }
  }

  func takeOutput(_ bytes: Data) {
    tail.add(bytes)
    order.onOutput?(bytes)
  }

  func finish(_ result: Result<Int32, any Error>, wasCutAtEnd: Bool = false) {
    limit?.cancel()
    feeding?.cancel()
    answer.resume(
      with: result.map {
        MachineExit(
          code: forced ?? $0, output: tail.data(wasCutAtEnd: wasCutAtEnd),
          wasTruncated: tail.wasTruncated)
      })
  }
}
