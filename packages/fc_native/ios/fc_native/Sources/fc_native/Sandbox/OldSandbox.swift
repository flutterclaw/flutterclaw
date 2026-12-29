import Foundation

/// The Linux of FlutterClaw 1, which lies in `folder`, where the user sees it in *Files*. The machine
/// cannot be used any more, but what was kept in the home directory moves to the new one of `heir`.
struct OldSandbox {
  /// All agents of version 1 had one home. It goes to the one that was active then, which has this id
  /// after the migration (`LocalAgents.firstId`). The name is that of `ShellOwner`.
  static let heir = "agent:default"

  let folder: URL
  private var manager: FileManager { .default }

  /// What the user or an agent put there: the home, and the folder that both could reach.
  var kept: [URL] {
    ["root", "shared"].map { folder.appendingPathComponent($0, isDirectory: true) }.filter {
      let names = try? manager.contentsOfDirectory(atPath: $0.path)
      return names?.isEmpty == false
    }
  }

  /// Frees some 100 MB at once. The rest goes with `delete`.
  func deleteMachine() throws {
    guard manager.fileExists(atPath: folder.path) else { return }
    if kept.isEmpty { return try delete() }
    for name in try manager.contentsOfDirectory(atPath: folder.path)
    where !["root", "shared"].contains(name) {
      try manager.removeItem(at: folder.appendingPathComponent(name))
    }
  }

  func delete() throws {
    guard manager.fileExists(atPath: folder.path) else { return }
    try manager.removeItem(at: folder)
  }
}
