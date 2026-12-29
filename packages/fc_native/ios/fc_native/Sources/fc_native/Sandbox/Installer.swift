import Foundation

/// What `Installer` does right now. The names go to Dart.
enum InstallStage: String {
  case download, verify, unpack, packages, check
}

/// Builds a new system on a disk of its own and switches to it when it works.
///
/// There is one machine, so nobody can run a command meanwhile. The system before stays as it is until the
/// new one works, and what its owners have in their homes is carried over.
@MainActor
struct Installer {
  private static let hourSeconds: Double = 3600
  private static let checkSeconds: Double = 600

  let files: SandboxFiles
  let old: OldSandbox
  let room: MachineRoom
  let image: SystemImage
  let fetcher: any Fetching
  let freeBytes: () -> Int64?
  let onProgress: (InstallStage, _ done: Int64, _ total: Int64) -> Void

  func run() async throws {
    do {
      try await install()
    } catch {
      // Whatever went wrong may only be that something else has filled the storage meanwhile.
      guard !(error is CancellationError), !Task.isCancelled, isFull(8 << 20) else { throw error }
      throw noSpace()
    }
  }

  private func isFull(_ needed: Int64) -> Bool { freeBytes().map { $0 < needed } ?? false }

  private func noSpace() -> NativeError {
    let needed = SystemImage.neededBytes >> 20
    return NativeError(
      code: "noSpace", message: "Needs \(needed) MB of free storage", details: nil)
  }

  private func install() async throws {
    if isFull(SystemImage.neededBytes) { throw noSpace() }
    try files.prepare()
    try files.deleteUnused()
    let archive = try await Download(file: image.archive, folder: files.download, fetcher: fetcher)
      .run(onVerify: { onProgress(.verify, 0, 0) }) { onProgress(.download, $0, $1) }
    onProgress(.unpack, 0, 0)
    let disk = files.newDisk()
    var isOldHomeSafe = false
    do {
      let homes = try await takeHomes()
      try Task.checkCancellation()
      await room.use(files.disk(disk))
      try await makeSystem(from: archive)
      try await check()
      for home in homes { try await put(home) }
      isOldHomeSafe = await adoptOldHome()
      try Task.checkCancellation()
      // Everything has to be on the disk before anybody counts on it.
      await room.turnOff()
      try files.setSystem(SandboxFiles.System(version: image.version, disk: disk))
    } catch {
      await room.use(files.system.map { files.disk($0.disk) })
      try? files.deleteUnused()
      try? files.delete(files.passing)
      throw error
    }
    // The system works. Whatever stays behind here is deleted with the next one.
    do {
      try files.deleteUnused()
      try files.delete(files.download)
      try files.delete(files.passing)
      if isOldHomeSafe { try old.delete() }
    } catch {
      Log.system.error("An old system could not be deleted: \(error)")
    }
  }

  private func makeSystem(from archive: URL) async throws {
    var lines = LineReader()
    try await execute(
      .install(archive: archive, version: image.version, packages: image.packages),
      seconds: Self.hourSeconds
    ) { bytes in
      for line in lines.read(bytes) {
        if let (done, total) = Self.counter(in: line) { onProgress(.packages, done, total) }
      }
    }
  }

  /// Decides about `ready`: only a system that can do what agents ask of it is one.
  private func check() async throws {
    onProgress(.check, 0, 0)
    let command = MachineCommand(
      owner: SandboxFiles.nameOf(owner: "install"),
      arguments: ["/bin/bash", "-lc", Conformance.script])
    let exit = try await execute(.run(command.withoutInput), seconds: Self.checkSeconds)
    guard let last = Self.lines(of: exit).last, last == Conformance.passed else {
      throw NativeError(
        code: "failed", message: "The new system does not work: \(Self.end(of: exit))", details: nil
      )
    }
  }

  // MARK: Homes

  private struct Home {
    let owner: String
    let passage: URL
  }

  /// Everything that owners have in the system in use. If one of them cannot be read, it stays in use.
  private func takeHomes() async throws -> [Home] {
    guard let system = files.system, files.isIntact(system) else {
      try files.setOwners([])
      return []
    }
    await room.use(files.disk(system.disk))
    var homes: [Home] = []
    for owner in files.owners.sorted() {
      let home = Home(owner: owner, passage: try files.newPassage())
      try await carry(home, "cd && tar -cf /mnt/home.tar .")
      homes.append(home)
    }
    return homes
  }

  private func put(_ home: Home) async throws {
    try await carry(home, "cd && tar -xpf /mnt/home.tar")
    try files.delete(home.passage)
  }

  private func carry(_ home: Home, _ script: String) async throws {
    var command = MachineCommand(owner: home.owner, arguments: ["/bin/sh", "-c", script])
    command.mounts = [MachineCommand.Mount(host: home.passage.path, guest: "/mnt")]
    try await execute(.run(command), seconds: Self.hourSeconds)
  }

  /// What version 1 kept goes to a directory of its own in the home of the agent that was active then.
  /// The new system does not depend on it. Returns false when that has to be tried again next time.
  private func adoptOldHome() async -> Bool {
    let kept = old.kept
    guard !kept.isEmpty else { return true }
    let owner = SandboxFiles.nameOf(owner: OldSandbox.heir)
    var command = MachineCommand(
      owner: owner,
      arguments: [
        "/bin/sh", "-c", "mkdir -p ~/flutterclaw-1 && cp -a /mnt/* ~/flutterclaw-1/",
      ])
    command.mounts = kept.map {
      MachineCommand.Mount(
        host: $0.path, guest: "/mnt/\($0.lastPathComponent)", isReadOnly: true)
    }
    do {
      try await execute(.run(command), seconds: Self.hourSeconds)
      try files.setOwners(files.owners.union([owner]))
      return true
    } catch {
      Log.system.error("The old home could not be moved: \(error)")
      return false
    }
  }

  // MARK: -

  @discardableResult
  private func execute(
    _ what: MachineOrder.What, seconds: Double, onOutput: ((Data) -> Void)? = nil
  ) async throws -> MachineExit {
    let order = MachineOrder(
      id: "install-\(UUID().uuidString)", what: what, limitSeconds: seconds, onOutput: onOutput)
    let (room, id) = (room, order.id)
    let exit = try await withTaskCancellationHandler {
      try await room.run(order)
    } onCancel: {
      Task { @MainActor in room.cancel(id) }
    }
    try Task.checkCancellation()
    guard exit.code == 0 else {
      throw NativeError(
        code: "failed", message: "Installing failed: \(Self.end(of: exit))", details: nil)
    }
    return exit
  }

  /// Lines such as `( 3/51) Installing bash (5.3.9-r2)`.
  private static func counter(in line: String) -> (Int64, Int64)? {
    guard line.hasPrefix("("), let end = line.firstIndex(of: ")") else { return nil }
    let numbers = line[line.index(after: line.startIndex)..<end].split(separator: "/")
      .compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
    return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
  }

  private static func lines(of exit: MachineExit) -> [Substring] {
    String(decoding: exit.output, as: UTF8.self).split(whereSeparator: \.isNewline)
  }

  private static func end(of exit: MachineExit) -> String {
    "code \(exit.code), \(lines(of: exit).suffix(5).joined(separator: " | "))"
  }
}

/// Puts lines together that arrive in pieces.
struct LineReader {
  private var rest = Data()

  mutating func read(_ bytes: Data) -> [String] {
    rest.append(bytes)
    guard let end = rest.lastIndex(of: 0x0A) else { return [] }
    let lines = rest[..<end].split(separator: 0x0A)
    rest = Data(rest[rest.index(after: end)...])
    return lines.map { String(decoding: $0, as: UTF8.self) }
  }
}
