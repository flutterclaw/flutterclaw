import XCTest

@testable import fc_native

/// How Linux comes to an iPhone, and what is left when that fails.
@MainActor
final class SandboxInstallTests: XCTestCase {
  private static let whole = FakeServer.Answer(body: ["abc"])

  /// What a system that works says to the script that looks at it.
  private func working(_ command: MachineCommand) -> FakeMachine.Answer {
    switch command.arguments.last {
    case _ where command.arguments.first == "install":
      return .prints(["(1/2) Installing a\n(2/", "2) Installing b\n"], code: 0)
    case Conformance.script: return .prints(["\(Conformance.passed)\n"], code: 0)
    default: return .prints([], code: 0)
    }
  }

  // MARK: Download

  func testAnInterruptedDownloadGoesOnWhereItStopped() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    let server = FakeServer(
      .init(body: ["a"], breaks: true),
      .init(status: 206, headers: ["Content-Range": "bytes 1-2/3"], body: ["b", "c"]))
    let download = Download(
      file: SandboxLab.archive, folder: lab.files.download, fetcher: server)
    do {
      _ = try await download.run { _, _ in }
      XCTFail("The connection broke")
    } catch {
      XCTAssertTrue(error is URLError)
    }
    var steps: [Int64] = []
    let file = try await download.run { done, _ in steps.append(done) }
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "abc")
    XCTAssertEqual(server.ranges, [nil, "bytes=1-"])
    XCTAssertEqual(steps, [1, 2, 3])
    // It is there, so nobody is asked.
    _ = try await download.run { _, _ in }
    XCTAssertEqual(server.ranges.count, 2)
  }

  func testAFileThatIsNotTheRightOneIsNeverUsed() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    // The server changed the file in between, and then knows nothing of parts.
    try lab.write("x", to: "system.tar.gz.part", in: lab.files.download)
    let server = FakeServer(
      .init(status: 206, headers: ["Content-Range": "bytes 1-2/3"], body: ["bc"]),
      Self.whole)
    let download = Download(file: SandboxLab.archive, folder: lab.files.download, fetcher: server)
    let file = try await download.run { _, _ in }
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "abc")
    XCTAssertEqual(server.ranges, ["bytes=1-", nil])

    try FileManager.default.removeItem(at: file)
    let other = Download(
      file: SandboxLab.archive, folder: lab.files.download,
      fetcher: FakeServer(.init(body: ["abcd"]), .init(body: ["abd"])))
    await assertFails("failed") { try await other.run { _, _ in } }
    let gone = Download(
      file: SandboxLab.archive, folder: lab.files.download, fetcher: FakeServer(.init(status: 404)))
    await assertFails("failed") { try await gone.run { _, _ in } }
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: lab.files.download.path), [])
  }

  // MARK: Installation

  func testInstallationTellsHowFarItIsAndEndsReady() async throws {
    let lab = try SandboxLab(version: nil, server: FakeServer(Self.whole))
    defer { lab.close() }
    lab.machine.answer = working
    XCTAssertEqual(lab.sandbox.status().phase, .missing)
    XCTAssertEqual(lab.sandbox.status().downloadBytes, 10)
    await assertFails("missing") { try await lab.sandbox.run(lab.command("ls")) }
    let events = lab.sandbox.events.stream()
    try await lab.sandbox.install()
    lab.sandbox.events.disconnect()

    var told: [String] = []
    for try await event in events {
      switch event {
      case let progress as SandboxInstallProgress:
        told.append("\(progress.stage) \(progress.done)/\(progress.total)")
      case let change as SandboxChanged: told.append("\(change.status.phase)")
      default: XCTFail("Nothing ran")
      }
    }
    XCTAssertEqual(
      told,
      [
        "installing", "download 0/3", "download 3/3", "verify 0/0", "unpack 0/0", "packages 1/2",
        "packages 2/2", "check 0/0", "ready",
      ])
    let status = lab.sandbox.status()
    XCTAssertEqual(status.version, "2")
    XCTAssertGreaterThan(status.bytesOnDisk, 0)
    // Everything is on the disk before anybody counts on it.
    XCTAssertEqual(lab.machine.log, ["start", "install 2", "run", "stop"])
    XCTAssertFalse(FileManager.default.fileExists(atPath: lab.files.download.path))
    let values = try lab.files.base.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  func testAnUpdateKeepsTheHomesOfEverybody() async throws {
    let lab = try SandboxLab(version: "1", server: FakeServer(Self.whole))
    defer { lab.close() }
    _ = try await lab.sandbox.run(lab.command("ls"))
    XCTAssertEqual(lab.sandbox.status().phase, .outdated, "It still works")
    lab.machine.answer = working
    try await lab.sandbox.install()
    XCTAssertEqual(lab.sandbox.status().phase, .ready)
    XCTAssertEqual(lab.machine.setups.map(\.disk.lastPathComponent), ["disk-1.img", "disk-2.img"])
    let owner = SandboxFiles.nameOf(owner: "agent:a")
    let carried = lab.machine.commands.filter { $0.mounts.first?.guest == "/mnt" }
    XCTAssertEqual(carried.map(\.owner), [owner, owner])
    XCTAssertEqual(carried[0].mounts, carried[1].mounts)
    XCTAssertTrue(
      carried[0].arguments[2].contains("-cf") && carried[1].arguments[2].contains("-xpf"))
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: lab.files.disk("disk-1.img").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: lab.files.passing.path))
    let check = lab.machine.commands.first { $0.arguments.last == Conformance.script }
    XCTAssertEqual(
      check?.arguments[2], "exec \"$@\" < /dev/null",
      "`rg` would search a pipe instead of the files")
  }

  func testAnUpdateThatFailsLeavesTheSystemBefore() async throws {
    let lab = try SandboxLab(version: "1", server: FakeServer(Self.whole))
    defer { lab.close() }
    lab.machine.answer = { command in
      command.arguments.last == Conformance.script
        ? .prints(["sandbox: failed at search\n"], code: 1) : .prints([], code: 0)
    }
    await assertFails("failed") { try await lab.sandbox.install() }
    XCTAssertEqual(lab.sandbox.status().phase, .outdated)
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: lab.files.disk("disk-2.img").path))
    lab.machine.answer = { _ in .prints(["here"], code: 0) }
    let result = try await lab.sandbox.run(lab.command("ls"))
    XCTAssertEqual(result.text, "here")
    XCTAssertEqual(lab.machine.setups.last?.disk.lastPathComponent, "disk-1.img")
  }

  func testAnInstallationEndsWhenTheUserOrThePhoneWantsIt() async throws {
    let lab = try SandboxLab(version: nil, server: FakeServer(Self.whole))
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    let first = Task { try await lab.sandbox.install() }
    await until("it installs") { lab.machine.commands.count == 1 }
    XCTAssertEqual(lab.sandbox.status().phase, .installing)
    await assertFails("failed") { try await lab.sandbox.install() }
    lab.sandbox.cancelInstall()
    await assertFails("cancelled") { try await first.value }
    XCTAssertEqual(lab.sandbox.status().phase, .missing)

    // The archive is there from before.
    let second = Task { try await lab.sandbox.install() }
    await until("it installs again") { lab.machine.commands.count == 2 }
    await lab.sandbox.prepareForSuspension()
    await assertFails("background") { try await second.value }
    XCTAssertFalse(lab.sandbox.isAwake)
  }

  func testAFullPhoneSaysSo() async throws {
    let lab = try SandboxLab(version: nil, server: FakeServer(Self.whole))
    defer { lab.close() }
    lab.free = SystemImage.neededBytes - 1
    await assertFails("noSpace") { try await lab.sandbox.install() }
    lab.free = 1 << 40
    lab.machine.answer = { _ in
      // It was used up meanwhile.
      MainActor.assumeIsolated { lab.free = 0 }
      return .prints(["No space left on device\n"], code: 1)
    }
    await assertFails("noSpace") { try await lab.sandbox.install() }
  }

  func testRemovingLeavesNothing() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    let running = Task { try await lab.sandbox.run(lab.command("sleep")) }
    await until("it runs") { lab.machine.commands.count == 1 }
    try await lab.sandbox.remove()
    let ended = try await running.value
    XCTAssertEqual(ended.exitCode, 130)
    XCTAssertEqual(lab.machine.log.last, "stop")
    XCTAssertEqual(lab.sandbox.status().phase, .missing)
    XCTAssertFalse(FileManager.default.fileExists(atPath: lab.files.base.path))
  }

  func testABuildWithoutTheMachineHasNoLinux() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.isIncluded = false
    XCTAssertEqual(lab.sandbox.status().phase, .unsupported)
    await assertFails("unsupported") { try await lab.sandbox.install() }
    await assertFails("unsupported") { try await lab.sandbox.run(lab.command("ls")) }
    try await lab.sandbox.forget("agent:a")
  }

  func testWhatWasLeftBehindIsDeletedButNotTheSystem() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    try lab.write("half", to: "disk-2.img", in: lab.files.base)
    try lab.write("script", to: "x/command.sh", in: lab.files.passing)
    lab.sandbox.tidyUp()
    let left = try FileManager.default.contentsOfDirectory(atPath: lab.files.base.path)
    XCTAssertEqual(left.sorted(), ["current", "disk-1.img"])
  }

  // MARK: Version 1

  func testTheOldMachineGoesAndTheOldHomeMoves() async throws {
    let lab = try SandboxLab(version: nil, server: FakeServer(Self.whole))
    defer { lab.close() }
    try lab.write("wasm", to: "alpine-ios-sandbox.wasm", in: lab.old)
    try lab.write("1", to: ".wasm_version", in: lab.old)
    try lab.write("mine", to: "root/notes.txt", in: lab.old)
    try FileManager.default.createDirectory(
      at: lab.old.appendingPathComponent("shared"), withIntermediateDirectories: true)
    lab.sandbox.tidyUp()
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: lab.old.path).sorted(),
      ["root", "shared"])

    lab.machine.answer = working
    try await lab.sandbox.install()
    let moved = try XCTUnwrap(lab.machine.commands.last)
    XCTAssertEqual(moved.owner, SandboxFiles.nameOf(owner: "agent:default"))
    XCTAssertEqual(moved.mounts.map(\.guest), ["/mnt/root"])
    XCTAssertEqual(moved.mounts.map(\.isReadOnly), [true])
    XCTAssertFalse(FileManager.default.fileExists(atPath: lab.old.path))
  }

  func testAnOldSandboxWithoutFilesGoesAtOnce() throws {
    let lab = try SandboxLab(version: nil)
    defer { lab.close() }
    try lab.write("wasm", to: "alpine-ios-sandbox.wasm", in: lab.old)
    lab.sandbox.tidyUp()
    XCTAssertFalse(FileManager.default.fileExists(atPath: lab.old.path))
    lab.sandbox.tidyUp()
  }
}
