import Foundation

/// A Linux machine inside this process. `LinkedMachine` is the real one.
///
/// Every function may be called from any thread. What the machine says comes on a thread of its own, in
/// order.
protocol Machine: AnyObject, Sendable {
  /// Whether this build came with everything that a machine needs.
  var isIncluded: Bool { get }

  /// Returns at once. The events say how it goes on.
  func start(_ setup: MachineSetup, onEvent: @escaping @Sendable (MachineEvent) -> Void) throws

  /// Writes everything to the disk and switches the machine off. Blocks until that is done, and ends
  /// what still runs.
  func stop()

  /// Commands and background processes that still live.
  var processes: Int { get }

  /// The system on the disk, or nil when there is none that can be used. Only while the machine is on.
  func installedVersion() throws -> String?

  /// Empties the disk and puts a system on it. Output and end come as those of a command.
  func install(archive: URL, version: String, packages: [String]) throws -> UInt32

  func run(_ command: MachineCommand) throws -> UInt32

  /// Fails with `busy` when the command has to read first.
  func write(_ bytes: Data, to id: UInt32) throws

  /// The command reads the end of its input behind what was written.
  func closeInput(of id: UInt32) throws

  /// Ends the command and everything it started, also after it has ended itself.
  func kill(_ id: UInt32) throws

  /// Ends everything of the owner and deletes its home and its temporary files. May take a while.
  func forget(_ owner: String) throws
}

struct MachineSetup: Sendable, Equatable {
  /// Made as a file with holes when it is missing.
  var disk: URL
  var diskBytes: UInt64
  var memoryMiB: UInt32
}

struct MachineCommand: Sendable, Equatable {
  struct Mount: Sendable, Equatable {
    var host: String
    var guest: String
    var isReadOnly = false
  }

  /// Lower case letters, digits, `-` and `_`.
  var owner: String
  /// The first is looked up in the PATH of the system.
  var arguments: [String]
  var environment: [String: String] = [:]
  /// The home of the owner if nil.
  var workingDirectory: String?
  var mounts: [Mount] = []

  /// The same for a command that gets no input. An empty pipe would do as well for most programs, but
  /// `rg` and others search their input instead of the directory when it is a pipe.
  var withoutInput: MachineCommand {
    var command = self
    command.arguments = ["/bin/sh", "-c", "exec \"$@\" < /dev/null", "sandbox"] + arguments
    return command
  }
}

enum MachineEvent: Sendable, Equatable {
  /// It takes commands.
  case ready
  /// It ended by itself. It can be started again.
  case failed(String)
  /// Both outputs of a command together, in the order in which it wrote them.
  case output(UInt32, Data)
  /// The main process is over, even if it left others running. All its output came before.
  case ended(UInt32, Int32)
}

enum MachineFailure: Error, Equatable {
  /// The machine is off, or still starting.
  case notReady
  /// No such program, or a file is missing.
  case notFound
  case busy
  case invalid
  case noSpace
  case system
}

/// A build without the machine.
final class NoMachine: Machine {
  let isIncluded = false
  let processes = 0

  func start(_ setup: MachineSetup, onEvent: @escaping @Sendable (MachineEvent) -> Void) throws {
    throw MachineFailure.notFound
  }

  func stop() {}
  func installedVersion() throws -> String? { nil }

  func install(archive: URL, version: String, packages: [String]) throws -> UInt32 {
    throw MachineFailure.notReady
  }

  func run(_ command: MachineCommand) throws -> UInt32 { throw MachineFailure.notReady }
  func write(_ bytes: Data, to id: UInt32) throws { throw MachineFailure.notReady }
  func closeInput(of id: UInt32) throws { throw MachineFailure.notReady }
  func kill(_ id: UInt32) throws { throw MachineFailure.notReady }
  func forget(_ owner: String) throws { throw MachineFailure.notReady }
}
