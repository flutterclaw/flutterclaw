import Foundation

/// One value in a small JSON file that the app and its extensions exchange.
///
/// The file is replaced as a whole, so a widget never reads half of a change. It can be read as
/// soon as the phone was unlocked once after a restart, which is what widgets on the lock screen
/// need.
public struct SharedFile<Value: Codable & Sendable>: Sendable {
  private let url: URL?

  /// Without a `folder` nothing can be written and nothing is read.
  public init(_ name: String, in folder: URL? = AppGroup.container) {
    url = folder?.appendingPathComponent(name, isDirectory: false)
  }

  /// Nil when nothing was written yet or what is there cannot be understood.
  public func read() -> Value? {
    guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
    do {
      return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    } catch {
      Log.shared.error("Cannot read \(url.lastPathComponent, privacy: .public): \(error)")
      return nil
    }
  }

  public func write(_ value: Value) throws {
    guard let url else { throw CocoaError(.fileNoSuchFile) }
    try JSONEncoder().encode(value).write(
      to: url,
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    )
  }

  public func remove() {
    guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      try FileManager.default.removeItem(at: url)
    } catch {
      Log.shared.error("Cannot remove \(url.lastPathComponent, privacy: .public): \(error)")
    }
  }
}
