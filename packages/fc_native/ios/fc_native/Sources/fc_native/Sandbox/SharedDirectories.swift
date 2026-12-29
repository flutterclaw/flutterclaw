import Foundation

/// The directories of the app that commands may see: those at least two levels below one of the roots.
/// The level right below holds the database and the settings next to the workspaces.
struct SharedDirectories: Sendable {
  private struct Root {
    let given: [String]
    let real: [String]
  }

  /// Places of the system that must not be covered, and those where every owner has something already.
  private static let reserved = ["/dev", "/proc", "/sys"]
  private static let own = ["/", "/root", "/tmp"]

  private let roots: [Root]
  private let hidden: [String]

  /// - Parameter hidden: a directory below the roots that is never shown, with everything in it.
  init(roots: [URL], hidden: URL) {
    self.roots = roots.map {
      Root(given: Self.parts(of: $0.path), real: Self.parts(of: Self.real($0.path) ?? $0.path))
    }
    self.hidden = Self.parts(of: Self.real(hidden.path) ?? hidden.path)
  }

  /// Checks both sides of `mount`.
  func open(_ mount: SandboxMount) throws -> MachineCommand.Mount {
    let guest = Self.path(of: Self.parts(of: mount.guestPath))
    let isPossible =
      mount.guestPath.hasPrefix("/") && !Self.own.contains(guest)
      && !Self.reserved.contains { guest == $0 || guest.hasPrefix("\($0)/") }
    guard isPossible, let host = find(mount.hostPath) else {
      throw NativeError(
        code: "failed", message: "Cannot show \(mount.hostPath) as \(mount.guestPath)", details: nil
      )
    }
    return MachineCommand.Mount(host: host, guest: guest)
  }

  /// The real place of `path`, or nil if commands must not see it.
  ///
  /// A command can replace a directory that it sees by a link to any other. The path would then still
  /// look right, so nothing below the root may be a link.
  func find(_ path: String) -> String? {
    guard path.hasPrefix("/") else { return nil }
    let wanted = Self.parts(of: path)
    for root in roots {
      guard let base = [root.given, root.real].first(where: { wanted.starts(with: $0) }) else {
        continue
      }
      guard wanted.count - base.count >= 2 else { return nil }
      let place = root.real + wanted.dropFirst(base.count)
      let path = Self.path(of: place)
      var isDirectory: ObjCBool = false
      guard !place.starts(with: hidden), Self.real(path) == path,
        FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else { return nil }
      return path
    }
    return nil
  }

  /// Without `.` and `..`, which are taken as they are written.
  private static func parts(of path: String) -> [String] {
    path.split(separator: "/").reduce(into: []) { parts, part in
      switch part {
      case ".": break
      case "..": _ = parts.popLast()
      default: parts.append(String(part))
      }
    }
  }

  private static func path(of parts: [String]) -> String { "/" + parts.joined(separator: "/") }

  /// Nil if it does not exist.
  private static func real(_ path: String) -> String? {
    guard let real = realpath(path, nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
  }
}
