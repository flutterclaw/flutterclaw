import XCTest

@testable import fc_native

/// Commands in the Linux of an iPhone and the life of its machine, with a machine that a test plays.
@MainActor
final class SandboxTests: XCTestCase {
  // MARK: Commands

  func testTheFirstCommandStartsTheMachineAndTheNextFindsItOn() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .prints(["one\n", "two\n"], code: 3) }
    let first = try await lab.sandbox.run(lab.command("ls"))
    XCTAssertEqual([first.text, "\(first.exitCode)"], ["one\ntwo\n", "3"])
    XCTAssertFalse(first.wasTruncated)
    _ = try await lab.sandbox.run(lab.command("ls", id: "b"))
    XCTAssertEqual(lab.machine.log, ["start", "run", "run"])
    let setup = try XCTUnwrap(lab.machine.setups.first)
    XCTAssertEqual(setup.disk, lab.files.disk("disk-1.img"))
    XCTAssertEqual(setup.memoryMiB, 256)
  }

  func testACommandSeesItsWorkspaceAndNothingOfTheApp() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    try lab.write("", to: "agents/a/note.txt", in: lab.support)
    let host = lab.support.appendingPathComponent("agents/a").path
    var command = lab.command("ls", mounts: [SandboxMount(hostPath: host, guestPath: "/workspace")])
    command.workingDirectory = "/workspace"
    command.environment = ["A": "1", "TERM": "xterm"]
    command.isLogin = true
    _ = try await lab.sandbox.run(command)
    let line = try XCTUnwrap(lab.machine.commands.first)
    XCTAssertEqual(line.mounts.map(\.guest), ["/workspace"])
    XCTAssertTrue(line.mounts[0].host.hasSuffix("/support/agents/a"))
    XCTAssertEqual(line.workingDirectory, "/workspace")
    XCTAssertEqual(line.environment["A"], "1")
    XCTAssertEqual(line.environment["TERM"], "xterm")
    XCTAssertEqual(Array(line.arguments.suffix(3)), ["/bin/bash", "-lc", "ls"])

    for path in ["agents", "native/linux", "agents/../native/linux", "missing/a"] {
      let mount = SandboxMount(
        hostPath: lab.support.appendingPathComponent(path).path, guestPath: "/workspace")
      await assertFails("failed") { try await lab.sandbox.run(lab.command("ls", mounts: [mount])) }
    }
    for guest in ["/", "/proc/1", "/tmp", "workspace"] {
      let mount = SandboxMount(hostPath: host, guestPath: guest)
      await assertFails("failed") { try await lab.sandbox.run(lab.command("ls", mounts: [mount])) }
    }
    // A command has put a link in the place of its workspace.
    let link = lab.support.appendingPathComponent("agents/b")
    try FileManager.default.createSymbolicLink(
      at: link, withDestinationURL: lab.support.appendingPathComponent("native"))
    let mount = SandboxMount(hostPath: link.path, guestPath: "/workspace")
    await assertFails("failed") { try await lab.sandbox.run(lab.command("ls", mounts: [mount])) }
    XCTAssertEqual(lab.machine.commands.count, 1)
  }

  func testCodesOfCommandsThatDoNotStart() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .fails(.notFound) }
    let missing = try await lab.sandbox.run(lab.command("x"))
    XCTAssertEqual(missing.exitCode, 127)
    lab.machine.answer = { _ in .prints(["no such directory\n"], code: 126) }
    let lost = try await lab.sandbox.run(lab.command("x"))
    XCTAssertEqual(lost.exitCode, 126)
    XCTAssertEqual(lab.sandbox.status().phase, .ready, "The system itself is there")
    await assertFails("failed") { try await lab.sandbox.run(lab.command("rm \0 -rf")) }

    lab.machine.disks = [:]
    lab.machine.answer = { _ in .fails(.notReady) }
    await assertFails("missing") { try await lab.sandbox.run(lab.command("x")) }
    XCTAssertEqual(lab.sandbox.status().phase, .broken)
    await assertFails("missing") { try await lab.sandbox.run(lab.command("x")) }
  }

  func testATimeoutEndsTheCommandAndKeepsWhatItSaid() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits(["so far"]) }
    async let result = lab.sandbox.run(lab.command("sleep 100", timeout: 5_000))
    await lab.time.pass(5)
    let late = try await result
    XCTAssertEqual([late.text, "\(late.exitCode)"], ["so far", "124"])
    XCTAssertEqual(lab.machine.log, ["start", "run", "kill 1"])
  }

  func testTheTimeCountsFromWhenTheMachineIsReady() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.startsAtOnce = false
    async let result = lab.sandbox.run(lab.command("ls", timeout: 1_000))
    await until("the machine starts") { lab.machine.log == ["start"] }
    XCTAssertFalse(lab.time.isWaiting(for: 1))
    lab.machine.say(.ready)
    let done = try await result
    XCTAssertEqual(done.exitCode, 0)
  }

  func testCancellationEndsACommandAlsoBeforeItRuns() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits(["x"]) }
    async let result = lab.sandbox.run(lab.command("sleep 100"))
    await until("it runs") { lab.machine.log == ["start", "run"] }
    lab.sandbox.cancel("a")
    let cancelled = try await result
    XCTAssertEqual([cancelled.text, "\(cancelled.exitCode)"], ["x", "130"])

    // All turns are taken.
    let ids = (0..<MachineRoom.mostAtOnce).map { "r\($0)" }
    let others = ids.map { id in Task { try await lab.sandbox.run(lab.command("sleep", id: id)) } }
    await until("all run") { lab.machine.commands.count == 1 + ids.count }
    async let waiting = lab.sandbox.run(lab.command("never", id: "w"))
    await until("it waits") { lab.sandbox.room.has("w") }
    lab.sandbox.cancel("w")
    let gone = try await waiting
    XCTAssertEqual(gone.exitCode, 130)
    XCTAssertEqual(lab.machine.commands.count, 1 + ids.count)
    ids.forEach(lab.sandbox.cancel)
    for other in others { _ = try await other.value }
  }

  func testOnlyTheEndOfALongOutputIsKept() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    let lines = (1...5_000).map { "line \($0)\n" }
    lab.machine.answer = { _ in .prints(lines, code: 0) }
    let result = try await lab.sandbox.run(lab.command("seq", most: 100))
    XCTAssertTrue(result.wasTruncated)
    XCTAssertEqual(result.output.data.count, 100)
    XCTAssertTrue(result.text.hasSuffix("line 4999\nline 5000\n"))
  }

  func testACutLeavesNoHalfCharacters() {
    var tail = OutputTail(limit: 4)
    tail.add(Data("aé€".utf8))
    XCTAssertTrue(tail.wasTruncated)
    XCTAssertEqual(tail.data(wasCutAtEnd: false), Data("€".utf8))
    var cut = OutputTail(limit: 10)
    cut.add(Data("ab€".utf8).dropLast())
    XCTAssertFalse(cut.wasTruncated)
    XCTAssertEqual(cut.data(wasCutAtEnd: true), Data("ab".utf8))
    XCTAssertEqual(cut.data(wasCutAtEnd: false).count, 4)
  }

  func testOutputComesWhileTheCommandRuns() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    var events = lab.sandbox.events.stream().makeAsyncIterator()
    lab.machine.answer = { _ in .waits(["one ", "two "]) }
    async let result = lab.sandbox.run(lab.command("x", streams: true))
    await until("it runs") { lab.machine.log == ["start", "run"] }
    await lab.time.pass(0.016)
    let first = try await events.next() as? SandboxOutput
    XCTAssertEqual(first?.id, "a")
    XCTAssertEqual(first.map { String(decoding: $0.bytes.data, as: UTF8.self) }, "one two ")
    lab.machine.say(.output(1, Data("three".utf8)))
    lab.machine.say(.ended(1, 0))
    // Whatever is left comes before the answer, without waiting for the next picture.
    let done = try await result
    let last = try await events.next() as? SandboxOutput
    XCTAssertEqual(last.map { String(decoding: $0.bytes.data, as: UTF8.self) }, "three")
    XCTAssertEqual(done.text, "one two three")
  }

  func testInputGoesInInPiecesAndEnds() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    lab.machine.refusedWrites = 1
    var typing = lab.command("cat", staysOpen: true)
    typing.stdin = .init(bytes: Data(repeating: 0x61, count: 100_000))
    let command = typing
    async let result = lab.sandbox.run(command)
    await until("it runs") { lab.machine.log == ["start", "run"] }
    lab.sandbox.write(Data("typed".utf8), to: "a")
    XCTAssertEqual(lab.machine.input, "", "The machine had no room yet")
    await lab.time.pass(MachineRoom.feedSeconds)
    await until("all was read") { lab.machine.input.count == 100_005 }
    lab.sandbox.write(nil, to: "a")
    XCTAssertTrue(lab.machine.input.hasSuffix("atyped|"))
    lab.sandbox.cancel("a")
    _ = try await result
    XCTAssertEqual(lab.machine.commands[0].arguments.first, "/bin/bash")

    // Without an input a command does not get a pipe, which `rg` would search.
    lab.machine.answer = { _ in .prints([], code: 0) }
    _ = try await lab.sandbox.run(lab.command("rg x", id: "b"))
    XCTAssertEqual(lab.machine.commands[1].arguments[2], "exec \"$@\" < /dev/null")
  }

  func testALongScriptComesInAFile() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    let script = "echo " + String(repeating: "x", count: 200_000)
    var read = ""
    lab.machine.answer = { command in
      let file = "\(command.mounts.last?.host ?? "")/command.sh"
      read = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
      return .prints([], code: 0)
    }
    _ = try await lab.sandbox.run(lab.command(script))
    XCTAssertEqual(read, script)
    let line = try XCTUnwrap(lab.machine.commands.first)
    XCTAssertEqual(line.arguments.last, "/run/command/command.sh")
    XCTAssertEqual(line.mounts.last?.isReadOnly, true)
    let left = try FileManager.default.contentsOfDirectory(atPath: lab.files.passing.path)
    XCTAssertEqual(left, [])
  }

  // MARK: Owners

  func testAnOwnerThatIsForgottenLeavesNothing() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    async let first = lab.sandbox.run(lab.command("sleep", id: "a", owner: "agent:a"))
    async let second = lab.sandbox.run(lab.command("sleep", id: "b", owner: "machine:Ü/../b"))
    await until("both run") { lab.machine.commands.count == 2 }
    let names = lab.machine.commands.map(\.owner)
    XCTAssertNotEqual(names[0], names[1])
    for name in names {
      XCTAssertNotNil(name.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
    }

    try await lab.sandbox.forget("agent:a")
    let ended = try await first
    XCTAssertEqual(ended.exitCode, 130)
    let own = SandboxFiles.nameOf(owner: "agent:a")
    XCTAssertEqual(lab.machine.log.last, "forget \(own)")
    XCTAssertTrue(lab.sandbox.room.has("b"), "The others go on")
    lab.sandbox.cancel("b")
    _ = try await second

    // Nobody has to start a machine for somebody who has nothing.
    await lab.sandbox.prepareForSuspension()
    let before = lab.machine.log
    try await lab.sandbox.forget("agent:a")
    try await lab.sandbox.forget("agent:never")
    XCTAssertEqual(lab.machine.log, before)
  }

  // MARK: The life of the machine

  func testTheMachineIsSwitchedOffWhenNobodyHasComeForAWhile() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.processes = 2
    _ = try await lab.sandbox.run(lab.command("server &"))
    XCTAssertEqual(lab.sandbox.status().backgroundJobs, 2)
    XCTAssertFalse(lab.time.isWaiting(for: MachineRoom.idleSeconds))
    await lab.time.pass(MachineRoom.lookSeconds)
    await until("it looks again") { lab.time.isWaiting(for: MachineRoom.lookSeconds) }
    lab.machine.processes = 0
    await lab.time.pass(MachineRoom.lookSeconds)
    await until("nothing is left") { lab.sandbox.status().backgroundJobs == 0 }
    await lab.time.pass(MachineRoom.idleSeconds)
    await until("it is off") { !lab.sandbox.isAwake }
    XCTAssertEqual(lab.machine.log, ["start", "run", "stop"])
    _ = try await lab.sandbox.run(lab.command("ls"))
    XCTAssertEqual(lab.machine.log.suffix(2), ["start", "run"])
  }

  func testMemoryIsGivenBackOnlyWhenNothingRuns() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    async let result = lab.sandbox.run(lab.command("make"))
    await until("it runs") { lab.machine.commands.count == 1 }
    lab.sandbox.room.memoryIsLow()
    lab.machine.processes = 1
    lab.machine.say(.ended(1, 0))
    _ = try await result
    lab.sandbox.room.memoryIsLow()
    XCTAssertEqual(lab.machine.log, ["start", "run"])
    lab.machine.processes = 0
    lab.sandbox.room.memoryIsLow()
    await until("it is off") { !lab.sandbox.isAwake }
    XCTAssertEqual(lab.machine.log, ["start", "run", "stop"])
  }

  func testNothingRunsOnWhenTheAppIsSuspended() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    XCTAssertFalse(lab.sandbox.isAwake)
    lab.machine.answer = { _ in .waits(["half"]) }
    _ = lab.sandbox.events.stream()
    async let result = lab.sandbox.run(lab.command("make", streams: true))
    await until("its output is there") { lab.time.isWaiting(for: 0.016) }
    await lab.sandbox.prepareForSuspension()
    XCTAssertEqual(lab.machine.log.last, "stop")
    XCTAssertFalse(lab.sandbox.isAwake)
    let cut = try await result
    XCTAssertEqual([cut.text, "\(cut.exitCode)"], ["half", "130"])
  }

  func testACommandThatComesWhileTheMachineStopsStartsItAgain() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    _ = try await lab.sandbox.run(lab.command("ls"))
    let gate = DispatchSemaphore(value: 0)
    lab.machine.gate = gate
    async let off: Void = lab.sandbox.prepareForSuspension()
    await until("it stops") { lab.machine.log.last == "stop" }
    async let result = lab.sandbox.run(lab.command("ls", id: "b"))
    await until("the command waits") { lab.sandbox.room.has("b") }
    XCTAssertEqual(lab.machine.log, ["start", "run", "stop"])
    gate.signal()
    await off
    let done = try await result
    XCTAssertEqual(done.exitCode, 0)
    XCTAssertEqual(lab.machine.log, ["start", "run", "stop", "start", "run"])
  }

  func testAMachineThatBreaksDownSaysThatNobodyKnowsWhatHappened() async throws {
    let lab = try SandboxLab()
    defer { lab.close() }
    lab.machine.answer = { _ in .waits([]) }
    let running = Task { try await lab.sandbox.run(lab.command("make")) }
    await until("it runs") { lab.machine.commands.count == 1 }
    lab.machine.say(.failed("panic"))
    await assertFails("failed") { try await running.value }
    lab.machine.answer = { _ in .prints([], code: 0) }
    let next = try await lab.sandbox.run(lab.command("ls"))
    XCTAssertEqual(next.exitCode, 0)

    await lab.sandbox.prepareForSuspension()
    lab.machine.startsAtOnce = false
    let waiting = Task { try await lab.sandbox.run(lab.command("ls")) }
    await lab.time.pass(MachineRoom.startSeconds)
    await assertFails("failed") { try await waiting.value }
  }

  /// The machine that is compiled into the app, with an empty disk. Everything else needs the network.
  func testTheMachineOfTheAppStarts() async throws {
    let machine = Sandbox.ofThisPhone().room.machine
    XCTAssertTrue(machine.isIncluded, "Files are missing in `Machine/`")
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let room = MachineRoom(machine: machine) { 256 }
    await room.use(folder.appendingPathComponent("disk.img", isDirectory: false))
    for _ in 0..<2 {
      let version = try await room.visit { try $0.installedVersion() }
      XCTAssertNil(version)
      await room.turnOff()
      XCTAssertFalse(room.isOn)
    }
  }

  func testMemoryOfTheMachineFitsThePhone() {
    let gigabyte: UInt64 = 1 << 30
    XCTAssertEqual(SystemImage.memoryMiB(physical: 4 * gigabyte, available: 2 * gigabyte), 256)
    XCTAssertEqual(SystemImage.memoryMiB(physical: 8 * gigabyte - 1, available: 3 * gigabyte), 512)
    XCTAssertEqual(SystemImage.memoryMiB(physical: 8 * gigabyte - 1, available: gigabyte), 256)
    XCTAssertEqual(
      SystemImage.memoryMiB(physical: 12 * gigabyte - 1, available: 6 * gigabyte), 1024)
    XCTAssertEqual(SystemImage.memoryMiB(physical: 16 * gigabyte, available: 0), 1024)
  }
}

@MainActor
func assertFails<Value: Sendable>(
  _ code: String, file: StaticString = #filePath, line: UInt = #line,
  _ action: () async throws -> Value
) async {
  do {
    _ = try await action()
    XCTFail("It worked", file: file, line: line)
  } catch {
    XCTAssertEqual((error as? NativeError)?.code, code, "\(error)", file: file, line: line)
  }
}
