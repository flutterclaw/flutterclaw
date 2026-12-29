import Foundation

/// Keeps the last `limit` bytes written to it.
struct OutputTail {
  private let limit: Int
  private var bytes = Data()
  private(set) var wasTruncated = false

  init(limit: Int) {
    self.limit = max(1, limit)
  }

  mutating func add(_ chunk: Data) {
    wasTruncated = wasTruncated || bytes.count + chunk.count > limit
    bytes.append(chunk.suffix(limit))
    // Not with each chunk, because that would copy everything again and again.
    if bytes.count > 2 * limit { bytes = Data(bytes.suffix(limit)) }
  }

  /// What is left, without the pieces of a UTF-8 character that a cut left at an edge. Whatever is not
  /// UTF-8 stays as it is.
  func data(wasCutAtEnd: Bool) -> Data {
    let tail = [UInt8](bytes.suffix(limit))
    let from = wasTruncated ? Self.leadingFragment(tail) : 0
    let to = wasCutAtEnd ? tail.count - Self.trailingFragment(tail[from...]) : tail.count
    return Data(tail[from..<to])
  }

  private static func isContinuation(_ byte: UInt8) -> Bool { byte & 0xC0 == 0x80 }

  private static func leadingFragment(_ data: [UInt8]) -> Int {
    let count = data.prefix(4).prefix(while: isContinuation).count
    // Four or more in a row are no character of ours to repair.
    return count > 3 ? 0 : count
  }

  private static func trailingFragment(_ data: ArraySlice<UInt8>) -> Int {
    guard let lead = data.suffix(4).lastIndex(where: { !isContinuation($0) }) else { return 0 }
    let wanted: Int
    switch data[lead] {
    case 0xF0...: wanted = 4
    case 0xE0...: wanted = 3
    case 0xC0...: wanted = 2
    default: wanted = 1
    }
    let length = data.endIndex - lead
    return wanted > length ? length : 0
  }
}

/// Joins what a command prints within one frame into one event. The machine is slower than the app that
/// shows it, so nothing has to wait here.
@MainActor
final class OutputBatcher {
  private static let frameSeconds = 0.016

  private let time: any SandboxTime
  private let emit: (Data) -> Void
  private var pending = Data()
  private var flushing: Task<Void, Never>?

  init(time: any SandboxTime, emit: @escaping (Data) -> Void) {
    self.time = time
    self.emit = emit
  }

  func add(_ bytes: Data) {
    pending.append(bytes)
    guard flushing == nil else { return }
    flushing = Task { [weak self, time] in
      do { try await time.sleep(seconds: Self.frameSeconds) } catch { return }
      self?.flush()
    }
  }

  func flush() {
    flushing?.cancel()
    flushing = nil
    guard !pending.isEmpty else { return }
    let batch = pending
    pending = Data()
    emit(batch)
  }
}
