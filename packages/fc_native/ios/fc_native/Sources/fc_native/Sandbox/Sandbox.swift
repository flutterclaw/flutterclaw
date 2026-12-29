import Flutter
import Foundation

/// The Linux system of the phone: installs it, runs commands in it and knows how it is.
///
/// It keeps the promises of `pigeons/sandbox.dart`, as `SandboxManager.kt` does on Android. There, Linux
/// programs are processes of the phone. iOS starts no other programs, so here they run in `Machine`.
@MainActor
final class Sandbox {
  /// A single argument can have 128 KiB on Linux, and scripts that contain a file are longer.
  private static let mostInArgument = 96 << 10

  /// A week.
  private static let mostSeconds: Double = 7 * 24 * 60 * 60
  private static let mostOutput: Int64 = 16 << 20

  let events = EventHub<any SandboxEvent>()
  let room: MachineRoom

  private let files: SandboxFiles
  private let old: OldSandbox
  private let shared: SharedDirectories
  private let image: SystemImage
  private let fetcher: any Fetching
  private let time: any SandboxTime
  private let freeBytes: () -> Int64?
  private var installation: Task<Void, any Error>?

  /// The machine works on another disk than that of the system in use.
  private var isBuilding = false

  /// Why an installation is cancelled: not by the user, but because the app has to stop.
  private var isLeaving = false

  init(
    room: MachineRoom, files: SandboxFiles, old: OldSandbox, shared: SharedDirectories,
    image: SystemImage = .current, fetcher: any Fetching = WebFetch(),
    time: any SandboxTime = RealTime(), freeBytes: @escaping () -> Int64?
  ) {
    self.room = room
    self.files = files
    self.old = old
    self.shared = shared
    self.image = image
    self.fetcher = fetcher
    self.time = time
    self.freeBytes = freeBytes
    room.onBackgroundChanged = { [weak self] in self?.changed() }
  }

  var isIncluded: Bool { room.machine.isIncluded }

  /// Once, when the app starts.
  func tidyUp() {
    attempt("delete the old machine") { try old.deleteMachine() }
    attempt("delete what an installation left behind") { try files.deleteUnused() }
    attempt("delete what passed by") { try files.delete(files.passing) }
  }

  func status() -> SandboxStatus {
    guard isIncluded else {
      return SandboxStatus(
        phase: .unsupported, version: nil, bytesOnDisk: 0, downloadBytes: 0, backgroundJobs: 0)
    }
    let system = files.system
    return SandboxStatus(
      phase: installation != nil ? .installing : phase(of: system), version: system?.version,
      bytesOnDisk: files.sizeOnDisk(), downloadBytes: image.downloadSize,
      backgroundJobs: Int64(room.backgroundProcesses))
  }

  private func phase(of system: SandboxFiles.System?) -> SandboxPhase {
    guard let system else { return .missing }
    if !files.isIntact(system) { return .broken }
    return system.version == image.version ? .ready : .outdated
  }

  private func changed() { send(SandboxChanged(status: status())) }

  /// Dart asks for the status when it starts, so what nobody hears is not kept.
  private func send(_ event: any SandboxEvent) {
    if events.isListening { events.send(event) }
  }

  // MARK: Installation

  func install() async throws {
    try requireMachine()
    guard installation == nil else {
      throw NativeError(code: "failed", message: "Linux is being installed already", details: nil)
    }
    var last: (InstallStage, Int64)?
    let installer = Installer(
      files: files, old: old, room: room, image: image, fetcher: fetcher, freeBytes: freeBytes
    ) { [weak self] stage, done, total in
      // Whole percents only, so that a fast network does not flood the app with events.
      if stage == .unpack { self?.isBuilding = true }
      let percent = total > 0 ? done * 100 / total : 0
      if let last, last == (stage, percent) { return }
      last = (stage, percent)
      self?.send(SandboxInstallProgress(stage: stage.rawValue, done: done, total: total))
    }
    let task = Task { try await installer.run() }
    installation = task
    isLeaving = false
    changed()
    defer {
      installation = nil
      isBuilding = false
      changed()
    }
    do {
      try await task.value
    } catch {
      guard task.isCancelled else { throw NativeError.wrapping(error) }
      throw isLeaving
        ? NativeError(code: "background", message: "The app had to stop", details: nil)
        : NativeError(code: "cancelled", message: "The installation was cancelled", details: nil)
    }
  }

  func cancelInstall() { installation?.cancel() }

  func remove() async throws {
    installation?.cancel()
    _ = await installation?.result
    await room.use(nil)
    try NativeError.wrap { try files.deleteEverything() }
    changed()
  }

  /// Ends what `owner` runs, also in the background, and deletes what it has for itself.
  func forget(_ owner: String) async throws {
    guard isIncluded else { return }
    if owner == OldSandbox.heir { try NativeError.wrap { try old.delete() } }
    let name = SandboxFiles.nameOf(owner: owner)
    room.cancelAll(of: name)
    // Everybody else has nothing here, and the machine does not have to start for it.
    guard files.owners.contains(name), let system = files.system else { return }
    guard installation == nil else {
      throw NativeError(code: "failed", message: "Linux is being installed", details: nil)
    }
    try await NativeError.wrap {
      if files.isIntact(system) {
        await room.use(files.disk(system.disk))
        try await room.visit { try $0.forget(name) }
      }
      try files.setOwners(files.owners.subtracting([name]))
    }
    changed()
  }

  // MARK: Commands

  /// Never throws for what the command does; a command that cannot start is a result too.
  func run(_ command: SandboxCommand) async throws -> SandboxResult {
    try requireMachine()
    try refuseNul(command)
    guard let system = files.system, files.isIntact(system) else {
      throw NativeError(code: "missing", message: "Linux is not installed", details: nil)
    }
    guard !isBuilding else {
      throw NativeError(
        code: "failed",
        message: "Linux is being replaced by a newer one. Try again in some minutes.",
        details: nil)
    }
    let name = SandboxFiles.nameOf(owner: command.owner)
    let batcher =
      command.streamsOutput
      ? OutputBatcher(time: time) { [weak self] in
        self?.send(SandboxOutput(id: command.id, bytes: FlutterStandardTypedData(bytes: $0)))
      } : nil
    let (order, passage) = try NativeError.wrap {
      if !files.owners.contains(name) { try files.setOwners(files.owners.union([name])) }
      return try self.order(for: command, owner: name, onOutput: batcher.map { b in { b.add($0) } })
    }
    defer { if let passage { attempt("delete a script") { try files.delete(passage) } } }
    await room.use(files.disk(system.disk))
    let exit: MachineExit
    do {
      exit = try await NativeError.wrap { try await room.run(order) }
    } catch {
      if (error as? NativeError)?.code == "missing" { await lookForDamage(system) }
      throw error
    }
    batcher?.flush()
    if exit.code == MachineExit.notFound || exit.code == MachineExit.notExecutable {
      await lookForDamage(system)
    }
    return SandboxResult(
      output: FlutterStandardTypedData(bytes: exit.output), exitCode: Int64(exit.code),
      wasTruncated: exit.wasTruncated)
  }

  func cancel(_ id: String) { room.cancel(id) }

  func write(_ bytes: Data?, to id: String) { room.write(bytes, to: id) }

  private func order(
    for command: SandboxCommand, owner: String, onOutput: ((Data) -> Void)?
  ) throws -> (MachineOrder, passage: URL?) {
    var line = MachineCommand(owner: owner, arguments: ["/bin/bash"])
    line.mounts = try command.mounts.map(shared.open)
    line.workingDirectory = command.workingDirectory
    line.environment = [
      "USER": "root", "LOGNAME": "root", "SHELL": "/bin/bash", "TMPDIR": "/tmp", "TERM": "dumb",
    ].merging(command.environment) { $1 }
    var passage: URL?
    let script = Data(command.command.utf8)
    if script.count < Self.mostInArgument {
      line.arguments += [command.isLogin ? "-lc" : "-c", command.command]
    } else {
      let folder = try files.newPassage()
      try script.write(to: folder.appendingPathComponent("command.sh"))
      line.mounts.append(
        MachineCommand.Mount(host: folder.path, guest: "/run/command", isReadOnly: true))
      line.arguments += (command.isLogin ? ["-l"] : []) + ["/run/command/command.sh"]
      passage = folder
    }
    if command.stdin == nil, !command.keepsInputOpen {
      // An empty pipe would do as well for most programs, but `rg` and others search their input instead
      // of the directory when it is a pipe.
      line.arguments =
        ["/bin/sh", "-c", "exec \"$@\" < /dev/null", "sandbox"] + line.arguments
    }
    var order = MachineOrder(
      id: command.id, what: .run(line),
      limitSeconds: min(Self.mostSeconds, max(0.001, Double(command.timeoutMillis) / 1000)))
    order.input = command.stdin?.data
    order.keepsInputOpen = command.keepsInputOpen
    order.mostOutput = Int(min(Self.mostOutput, max(1, command.maxOutputBytes)))
    order.onOutput = onOutput
    return (order, passage)
  }

  /// The system would cut the text there, and half a command can do anything.
  private func refuseNul(_ command: SandboxCommand) throws {
    let texts =
      [command.command, command.workingDirectory ?? ""]
      + command.environment.flatMap { [$0.key, $0.value] }
    guard texts.contains(where: { $0.utf8.contains(0) }) else { return }
    throw NativeError(
      code: "failed", message: "A command cannot contain a NUL character", details: nil)
  }

  /// A command that was not found may be a mistake in the command, or the system is gone from the disk.
  private func lookForDamage(_ system: SandboxFiles.System) async {
    guard !system.isDamaged else { return }
    do {
      let version = try await room.visit { try $0.installedVersion() }
      guard version == nil, files.system == system else { return }
      var damaged = system
      damaged.isDamaged = true
      try files.setSystem(damaged)
      changed()
    } catch {
      Log.system.error("The system could not be looked at: \(error)")
    }
  }

  // MARK: The life of the app

  /// The app is not on the screen, and nothing holds it any more. Returns when it can be suspended.
  func prepareForSuspension() async {
    isLeaving = true
    installation?.cancel()
    _ = await installation?.result
    await room.turnOff()
  }

  /// Whether `prepareForSuspension` has something to do.
  var isAwake: Bool { room.isOn || installation != nil }

  private func requireMachine() throws {
    guard isIncluded else {
      throw NativeError(code: "unsupported", message: "This build has no Linux", details: nil)
    }
  }

  private func attempt(_ what: String, _ action: () throws -> Void) {
    do { try action() } catch { Log.system.error("Cannot \(what): \(error)") }
  }
}
