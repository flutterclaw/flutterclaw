import CryptoKit
import Foundation

/// Asks a server. The body comes in pieces, so that a file that arrived in part can go on later.
protocol Fetching: Sendable {
  func fetch(_ request: URLRequest) async throws -> (
    response: HTTPURLResponse, body: AsyncThrowingStream<Data, any Error>
  )
}

/// Downloads `file` into `folder` and returns it once its hash is right.
///
/// An interrupted download stays as `.part` and goes on where it stopped, also after the process died.
/// Because the hash is checked over the whole file, a server that changed it in between can only cause a
/// second download, never a mix of two versions.
struct Download: Sendable {
  private static let attempts = 2

  let file: RemoteFile
  let folder: URL
  let fetcher: any Fetching

  private var target: URL { folder.appendingPathComponent(file.name, isDirectory: false) }
  private var part: URL { folder.appendingPathComponent("\(file.name).part", isDirectory: false) }

  func run(
    onVerify: @MainActor @Sendable () -> Void = {},
    onProgress: @MainActor @Sendable (_ done: Int64, _ total: Int64) -> Void
  ) async throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if try isRight(target) { return target }
    try removeIfThere(target)
    for _ in 0..<Self.attempts {
      if try size(of: part) < file.size { try await receive(onProgress) }
      try Task.checkCancellation()
      await onVerify()
      if try isRight(part) {
        try FileManager.default.moveItem(at: part, to: target)
        return target
      }
      // Whatever is in it is wrong, so there is nothing to continue from.
      try removeIfThere(part)
    }
    throw NativeError(
      code: "failed", message: "\(file.name) is not the expected file", details: nil)
  }

  private func receive(_ onProgress: @MainActor @Sendable (Int64, Int64) -> Void) async throws {
    let have = try size(of: part)
    var request = URLRequest(
      url: file.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
    // The bytes themselves count here, not what a server might compress on the way.
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
    let (response, body) = try await fetcher.fetch(request)
    let range = response.value(forHTTPHeaderField: "Content-Range") ?? ""
    let continues = response.statusCode == 206 && have > 0 && range.hasPrefix("bytes \(have)-")
    guard continues || response.statusCode == 200 else {
      throw NativeError(
        code: "failed", message: "\(file.url.host ?? "") answered with \(response.statusCode)",
        details: nil)
    }
    var done = continues ? have : 0
    if !continues { try Data().write(to: part) }
    let out = try FileHandle(forWritingTo: part)
    defer { try? out.close() }
    try out.seekToEnd()
    await onProgress(done, file.size)
    for try await chunk in body {
      done += Int64(chunk.count)
      // More than there should be is wrong in any case, and could be without an end.
      if done > file.size { break }
      try out.write(contentsOf: chunk)
      await onProgress(done, file.size)
    }
    try Task.checkCancellation()
    try out.synchronize()
    guard done >= file.size else {
      throw NativeError(
        code: "failed", message: "The connection ended after \(done) of \(file.size) bytes",
        details: nil)
    }
  }

  private func isRight(_ url: URL) throws -> Bool {
    guard try size(of: url) == file.size else { return false }
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var hash = SHA256()
    while let chunk = try input.read(upToCount: 1 << 18), !chunk.isEmpty {
      hash.update(data: chunk)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
  }

  /// 0 for a file that is not there.
  private func size(of url: URL) throws -> Int64 {
    guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.size] as? NSNumber)?.int64Value ?? 0
  }

  private func removeIfThere(_ url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    try FileManager.default.removeItem(at: url)
  }
}
