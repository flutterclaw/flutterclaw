import CryptoKit
import Foundation

/// Where the sandbox lives:
///
/// ```
/// current        version and disk of the system in use, and whether it is damaged
/// disk-<n>.img   one disk for each installation, with holes
/// owners         who has a home on the disk
/// download/      the archive, also half of it
/// passing/       scripts on their way in, and homes on their way to another disk
/// ```
///
/// A disk counts only once `current` names it, and that file is replaced in one step. An installation
/// that was interrupted therefore leaves a disk that nobody looks at. Nothing of this is in the backup
/// of the phone: a system can always be downloaded again.
struct SandboxFiles {
  struct System: Codable, Equatable {
    var version: String
    var disk: String
    var isDamaged = false
  }

  let base: URL
  let download: URL
  let passing: URL
  private let pointer: URL
  private let ownerList: URL
  private var manager: FileManager { .default }

  init(base: URL) {
    self.base = base
    download = base.appendingPathComponent("download", isDirectory: true)
    passing = base.appendingPathComponent("passing", isDirectory: true)
    pointer = base.appendingPathComponent("current", isDirectory: false)
    ownerList = base.appendingPathComponent("owners", isDirectory: false)
  }

  func prepare() throws {
    try manager.createDirectory(at: base, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var base = base
    try base.setResourceValues(values)
  }

  // MARK: The system

  /// Nil when nothing is installed, and before the phone is unlocked for the first time.
  var system: System? { (try? readSystem()) ?? nil }

  /// Fails when nobody can tell which system is in use.
  private func readSystem() throws -> System? {
    guard manager.fileExists(atPath: pointer.path) else { return nil }
    let data = try Data(contentsOf: pointer)
    return try? JSONDecoder().decode(System.self, from: data)
  }

  /// Whether it can still be used, as far as that can be seen from here.
  func isIntact(_ system: System) -> Bool {
    !system.isDamaged && manager.fileExists(atPath: disk(system.disk).path)
  }

  func setSystem(_ system: System) throws {
    try JSONEncoder().encode(system).write(to: pointer, options: .atomic)
  }

  func disk(_ name: String) -> URL { base.appendingPathComponent(name, isDirectory: false) }

  /// The name of a disk that does not exist yet.
  func newDisk() -> String {
    for number in 1... {
      let name = "disk-\(number).img"
      if !manager.fileExists(atPath: disk(name).path) { return name }
    }
    preconditionFailure("unreachable")
  }

  /// Deletes every disk but the one in use.
  func deleteUnused() throws {
    let used = try readSystem()?.disk
    guard manager.fileExists(atPath: base.path) else { return }
    for name in try manager.contentsOfDirectory(atPath: base.path)
    where name.hasPrefix("disk-") && name != used {
      try manager.removeItem(at: disk(name))
    }
  }

  func deleteEverything() throws { try delete(base) }

  func delete(_ url: URL) throws {
    guard manager.fileExists(atPath: url.path) else { return }
    try manager.removeItem(at: url)
  }

  /// What the disk and the rest really take, without the holes.
  func sizeOnDisk() -> Int64 {
    let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
    guard let files = manager.enumerator(at: base, includingPropertiesForKeys: keys) else {
      return 0
    }
    var size: Int64 = 0
    for case let file as URL in files {
      let values = try? file.resourceValues(forKeys: Set(keys))
      size += Int64(values?.totalFileAllocatedSize ?? 0)
    }
    return size
  }

  // MARK: Owners

  /// The names on the disk of those who have a home there.
  var owners: Set<String> {
    guard let text = try? String(contentsOf: ownerList, encoding: .utf8) else { return [] }
    return Set(text.split(separator: "\n").map(String.init))
  }

  func setOwners(_ owners: Set<String>) throws {
    try owners.sorted().joined(separator: "\n")
      .write(to: ownerList, atomically: true, encoding: .utf8)
  }

  /// An owner is an agent, or a machine that borrows the phone. Its name comes from outside and could be
  /// anything, so a hash of it stands for it, and no two owners have the same.
  static func nameOf(owner: String) -> String {
    SHA256.hash(data: Data(owner.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  // MARK: What passes by

  /// An empty folder that commands may be shown. Whoever asks for it deletes it.
  func newPassage() throws -> URL {
    let folder = passing.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}
