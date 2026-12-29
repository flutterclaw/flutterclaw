import XCTest

@testable import fc_native

/// A machine that does what a test says. It starts at once and forgets its disks when it is gone.
final class FakeMachine: Machine, @unchecked Sendable {
  enum Answer {
    case prints([String], code: Int32)
    /// It runs until somebody ends it, after it has printed this.
    case waits([String])
    case fails(MachineFailure)
  }

  private let lock = NSLock()
  private var onEvent: (@Sendable (MachineEvent) -> Void)?
  private var next: UInt32 = 0
  private var _log: [String] = []
  private var _commands: [MachineCommand] = []
  private var _disks: [String: String] = [:]
  private var _disk = ""
  private var _setups: [MachineSetup] = []
  private var _input = Data()

  /// What the machine was asked for, but not what it was asked about.
  var log: [String] { lock.withLock { _log } }
  var commands: [MachineCommand] { lock.withLock { _commands } }
  var setups: [MachineSetup] { lock.withLock { _setups } }

  /// What the commands got to read, and `|` for the end of it.
  var input: String { lock.withLock { String(decoding: _input, as: UTF8.self) } }

  /// The versions on the disks, by the name of the file.
  var disks: [String: String] {
    get { lock.withLock { _disks } }
    set { lock.withLock { _disks = newValue } }
  }

  // Set by the test before the machine gets to it.
  nonisolated(unsafe) var isIncluded = true
  nonisolated(unsafe) var processes = 0
  nonisolated(unsafe) var startsAtOnce = true
  nonisolated(unsafe) var refusedWrites = 0

  /// Holds the end of the machine until somebody signals.
  nonisolated(unsafe) var gate: DispatchSemaphore?
  nonisolated(unsafe) var answer: (MachineCommand) -> Answer = { _ in .prints([], code: 0) }

  func say(_ event: MachineEvent) { lock.withLock { onEvent }?(event) }

  private func note(_ what: String) { lock.withLock { _log.append(what) } }

  func start(_ setup: MachineSetup, onEvent: @escaping @Sendable (MachineEvent) -> Void) throws {
    note("start")
    lock.withLock {
      self.onEvent = onEvent
      _setups.append(setup)
      _disk = setup.disk.lastPathComponent
    }
    if !FileManager.default.fileExists(atPath: setup.disk.path) {
      try Data("disk".utf8).write(to: setup.disk)
    }
    if startsAtOnce { onEvent(.ready) }
  }

  func stop() {
    note("stop")
    gate?.wait()
  }

  func installedVersion() throws -> String? { lock.withLock { _disks[_disk] } }

  func install(archive: URL, version: String, packages: [String]) throws -> UInt32 {
    note("install \(version)")
    let command = MachineCommand(owner: "", arguments: ["install", archive.lastPathComponent])
    let id = try begin(command)
    lock.withLock { _disks[_disk] = version }
    return id
  }

  func run(_ command: MachineCommand) throws -> UInt32 {
    note("run")
    return try begin(command)
  }

  private func begin(_ command: MachineCommand) throws -> UInt32 {
    let id = lock.withLock {
      _commands.append(command)
      next += 1
      return next
    }
    switch answer(command) {
    case .prints(let texts, let code):
      for text in texts { say(.output(id, Data(text.utf8))) }
      say(.ended(id, code))
    case .waits(let texts):
      for text in texts { say(.output(id, Data(text.utf8))) }
    case .fails(let failure): throw failure
    }
    return id
  }

  func write(_ bytes: Data, to id: UInt32) throws {
    if refusedWrites > 0 {
      refusedWrites -= 1
      throw MachineFailure.busy
    }
    lock.withLock { _input.append(bytes) }
  }

  func closeInput(of id: UInt32) throws { lock.withLock { _input.append(contentsOf: "|".utf8) } }

  func kill(_ id: UInt32) throws {
    note("kill \(id)")
    say(.ended(id, 137))
  }

  func forget(_ owner: String) throws { note("forget \(owner)") }
}

/// Time that only passes when a test says so.
final class FakeSandboxTime: SandboxTime, @unchecked Sendable {
  private struct Sleeper {
    let seconds: Double
    let wake: CheckedContinuation<Void, any Error>
  }

  private let lock = NSLock()
  private var sleepers: [UUID: Sleeper] = [:]

  func sleep(seconds: Double) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { wake in
        let isLate = lock.withLock {
          let isCancelled = Task.isCancelled
          if !isCancelled { sleepers[id] = Sleeper(seconds: seconds, wake: wake) }
          return isCancelled
        }
        if isLate { wake.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      lock.withLock { sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
    }
  }

  func isWaiting(for seconds: Double) -> Bool {
    lock.withLock { sleepers.values.contains { $0.seconds == seconds } }
  }

  /// Ends the next wait that is as long as this, as soon as somebody waits so long.
  @MainActor
  func pass(_ seconds: Double) async {
    await until("somebody waits \(seconds) s") { isWaiting(for: seconds) }
    let found = lock.withLock {
      sleepers.first { $0.value.seconds == seconds }.flatMap {
        sleepers.removeValue(forKey: $0.key)
      }
    }
    found?.wake.resume()
  }
}

/// A server with answers that a test has written, one for each request.
final class FakeServer: Fetching, @unchecked Sendable {
  struct Answer {
    var status = 200
    var headers: [String: String] = [:]
    var body: [String] = []
    /// The connection breaks after the body.
    var breaks = false
  }

  private let lock = NSLock()
  private var answers: [Answer]
  private var _requests: [URLRequest] = []

  var ranges: [String?] {
    lock.withLock { _requests.map { $0.value(forHTTPHeaderField: "Range") } }
  }

  init(_ answers: Answer...) {
    self.answers = answers
  }

  func fetch(_ request: URLRequest) async throws -> (
    response: HTTPURLResponse, body: AsyncThrowingStream<Data, any Error>
  ) {
    let answer = lock.withLock { () -> Answer? in
      _requests.append(request)
      return answers.isEmpty ? nil : answers.removeFirst()
    }
    guard let answer, let url = request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)
    else { throw URLError(.notConnectedToInternet) }
    let body = AsyncThrowingStream<Data, any Error> { pieces in
      for piece in answer.body { pieces.yield(Data(piece.utf8)) }
      pieces.finish(throwing: answer.breaks ? URLError(.networkConnectionLost) : nil)
    }
    return (response, body)
  }
}

/// Lets everything else go on until `condition` holds.
@MainActor
func until(
  _ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
) async {
  let end = Date().addingTimeInterval(20)
  while !condition() {
    guard Date() < end else {
      XCTFail("Waited in vain until \(what)", file: file, line: line)
      return
    }
    await Task.yield()
  }
}

/// A sandbox with a folder, a machine and a time of its own.
@MainActor
final class SandboxLab {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("sandbox-\(UUID().uuidString)", isDirectory: true)
  let machine = FakeMachine()
  let time = FakeSandboxTime()
  let files: SandboxFiles
  let sandbox: Sandbox

  /// Free storage, as the phone tells.
  var free: Int64 = 1 << 40

  /// "abc", whose hash everybody knows.
  static let archive = RemoteFile(
    url: URL(string: "https://example.com/system.tar.gz")!, size: 3,
    sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

  var support: URL { root.appendingPathComponent("support", isDirectory: true) }
  var old: URL { root.appendingPathComponent("documents/sandbox", isDirectory: true) }

  /// - Parameter version: of the system that is there already.
  init(version: String? = "2", server: FakeServer = FakeServer()) throws {
    let support = root.appendingPathComponent("support", isDirectory: true)
    files = SandboxFiles(base: support.appendingPathComponent("native/linux", isDirectory: true))
    var free: () -> Int64? = { nil }
    sandbox = Sandbox(
      room: MachineRoom(machine: machine, time: time, memoryMiB: { 256 }), files: files,
      old: OldSandbox(folder: root.appendingPathComponent("documents/sandbox", isDirectory: true)),
      shared: SharedDirectories(roots: [support], hidden: support.appendingPathComponent("native")),
      image: SystemImage(version: "2", archive: Self.archive, packages: ["bash"], packagesSize: 7),
      fetcher: server, time: time, freeBytes: { free() })
    free = { [weak self] in self?.free }
    try files.prepare()
    if let version {
      try Data("disk".utf8).write(to: files.disk("disk-1.img"))
      try files.setSystem(SandboxFiles.System(version: version, disk: "disk-1.img"))
      machine.disks["disk-1.img"] = version
    }
  }

  func close() { try? FileManager.default.removeItem(at: root) }

  func command(
    _ text: String, id: String = "a", owner: String = "agent:a", mounts: [SandboxMount] = [],
    timeout: Int64 = 60_000, most: Int64 = 1_000, streams: Bool = false, staysOpen: Bool = false
  ) -> SandboxCommand {
    SandboxCommand(
      id: id, owner: owner, command: text, workingDirectory: nil, environment: [:], mounts: mounts,
      stdin: nil, timeoutMillis: timeout, isLogin: false, maxOutputBytes: most,
      streamsOutput: streams, keepsInputOpen: staysOpen)
  }

  /// Makes a folder and a file in it.
  func write(_ text: String, to path: String, in folder: URL) throws {
    let file = folder.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }
}

extension SandboxResult {
  var text: String { String(decoding: output.data, as: UTF8.self) }
}
