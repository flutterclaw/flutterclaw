import Foundation

/// What the user handed over from another app.
public struct ShareTicket: Codable, Equatable, Sendable {
  public struct File: Codable, Equatable, Sendable {
    /// As the other app called it.
    public var name: String
    public var mimeType: String

    /// Bytes.
    public var size: Int

    /// Relative to the folder of the ticket.
    public var path: String

    public init(name: String, mimeType: String, size: Int, path: String) {
      self.name = name
      self.mimeType = mimeType
      self.size = size
      self.path = path
    }
  }

  /// Nil for the default agent.
  public var agentId: String?
  public var text: String?
  public var link: String?
  public var files: [File]

  public init(agentId: String?, text: String?, link: String?, files: [File]) {
    self.agentId = agentId
    self.text = text
    self.link = link
    self.files = files
  }
}

/// The folder in which the share extension leaves things for the app.
///
/// Each share is a folder of its own, named after the time it was made. It is filled under a hidden
/// name and renamed at the end, so the app never sees half of one, even if the extension is killed
/// while it copies a video.
public struct ShareInbox: Sendable {
  /// Of the notification with which the extension asks the user to open the app.
  public static let notificationId = "fc.share"

  private static let ticketName = "ticket.json"

  private let root: URL

  public init(root: URL) {
    self.root = root
  }

  /// Nil without the app group.
  public static var shared: ShareInbox? {
    AppGroup.container.map {
      ShareInbox(root: $0.appendingPathComponent("shares", isDirectory: true))
    }
  }

  // MARK: Extension

  /// Makes the folder that files are copied into before `commit`.
  public func begin(now: Date = Date()) throws -> URL {
    // Not %d, which reads 32 bits: a time in milliseconds has more and would turn negative.
    let stamp = String(format: "%015lld", Int64(now.timeIntervalSince1970 * 1000))
    let folder = root.appendingPathComponent(".\(stamp)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Makes a finished share visible to the app.
  public func commit(_ ticket: ShareTicket, in draft: URL) throws {
    let ticketURL = draft.appendingPathComponent(Self.ticketName, isDirectory: false)
    try JSONEncoder().encode(ticket).write(to: ticketURL, options: .atomic)
    let name = String(draft.lastPathComponent.dropFirst())
    try FileManager.default.moveItem(
      at: draft, to: root.appendingPathComponent(name, isDirectory: true))
  }

  public func discard(_ draft: URL) {
    do {
      try FileManager.default.removeItem(at: draft)
    } catch {
      Log.shared.error("Cannot remove a share that was cancelled: \(error)")
    }
  }

  // MARK: App

  /// Moves every finished share into `target`, oldest first. Paths in the result are absolute.
  public func takeAll(into target: URL) -> [ShareTicket] {
    guard FileManager.default.fileExists(atPath: root.path) else { return [] }
    let folders: [URL]
    do {
      folders = try FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    } catch {
      Log.shared.error("Cannot list what was shared: \(error)")
      return []
    }
    return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }
      .compactMap { take($0, into: target) }
  }

  private func take(_ folder: URL, into target: URL) -> ShareTicket? {
    let manager = FileManager.default
    let moved = target.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
    do {
      try manager.createDirectory(at: target, withIntermediateDirectories: true)
      try manager.moveItem(at: folder, to: moved)
      let ticketURL = moved.appendingPathComponent(Self.ticketName, isDirectory: false)
      var ticket = try JSONDecoder().decode(ShareTicket.self, from: Data(contentsOf: ticketURL))
      try manager.removeItem(at: ticketURL)
      ticket.files = ticket.files.map { file in
        var file = file
        file.path = moved.appendingPathComponent(file.path, isDirectory: false).path
        return file
      }
      if ticket.files.isEmpty { try manager.removeItem(at: moved) }
      return ticket
    } catch {
      Log.shared.error("Cannot take what was shared: \(error)")
      try? manager.removeItem(at: moved)
      return nil
    }
  }

  /// Removes drafts of extensions that were killed.
  public func removeAbandonedDrafts(olderThan age: TimeInterval = 3600, now: Date = Date()) {
    guard FileManager.default.fileExists(atPath: root.path) else { return }
    do {
      for name in try FileManager.default.contentsOfDirectory(atPath: root.path) {
        guard name.hasPrefix("."), let millis = Double(name.dropFirst().prefix(15)),
          now.timeIntervalSince1970 - millis / 1000 > age
        else { continue }
        try FileManager.default.removeItem(at: root.appendingPathComponent(name))
      }
    } catch {
      Log.shared.error("Cannot clean up the shares: \(error)")
    }
  }
}
