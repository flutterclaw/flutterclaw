import Foundation

/// The one machine of the process and the commands in it.
///
/// The machine starts with the first thing that needs it. It is switched off some minutes after the last
/// command and the last background process ended, and earlier when somebody else needs the memory or iOS
/// is about to suspend the app. Whoever comes while it is being switched off waits and starts it again.
@MainActor
final class MachineRoom {
  private enum State { case off, starting, ready, stopping }

  /// An agent thinks between two commands, and a start takes seconds.
  static let idleSeconds: Double = 180
  static let startSeconds: Double = 90

  /// How long something that has to end may take for it.
  static let graceSeconds: Double = 2

  /// The machine does not say when a background process ends.
  static let lookSeconds: Double = 10

  /// The machine does not say when it has room again for the input of a command.
  static let feedSeconds: Double = 0.02

  /// The machine has one slow processor and little memory. The others wait for their turn.
  static let mostAtOnce = 4

  let machine: any Machine

  /// What commands left running, as it was seen last.
  private(set) var backgroundProcesses = 0
  var onBackgroundChanged: (() -> Void)?

  private let time: any SandboxTime
  private let memoryMiB: () -> UInt32
  private var state = State.off
  private var disk: URL?

  /// What a machine before the one that runs now still says is of no interest.
  private var generation = 0

  private var waiting: [MachineWork] = []
  private var running: [UInt32: MachineWork] = [:]
  private var visitors: [CheckedContinuation<Void, any Error>] = []
  private var visits = 0
  private var stopping: [CheckedContinuation<Void, Never>] = []

  /// Of the start, and later of the time in which nobody comes.
  private var clock: Task<Void, Never>?

  init(
    machine: any Machine, time: any SandboxTime = RealTime(), memoryMiB: @escaping () -> UInt32
  ) {
    self.machine = machine
    self.time = time
    self.memoryMiB = memoryMiB
  }

  var isOn: Bool { state != .off }

  /// Whether the command runs, or waits for its turn.
  func has(_ id: String) -> Bool { works.contains { $0.order.id == id } }

  private var works: [MachineWork] { waiting + running.values }

  /// The next start is with this disk. Ends what runs on another one.
  func use(_ disk: URL?) async {
    guard disk != self.disk else { return }
    await turnOff()
    self.disk = disk
  }

  // MARK: Commands

  /// Returns when the main process has ended. The time limit counts from the moment in which the machine
  /// is ready: whoever sets it cannot know that it has to start first.
  func run(_ order: MachineOrder) async throws -> MachineExit {
    guard !has(order.id) else {
      throw NativeError(
        code: "failed", message: "A command with the id \(order.id) is running", details: nil)
    }
    return try await withCheckedThrowingContinuation { answer in
      waiting.append(MachineWork(order, answer: answer))
      goOn()
    }
  }

  /// Adds to the input of a command that keeps it open. Nil ends it.
  func write(_ bytes: Data?, to id: String) {
    guard let work = works.first(where: { $0.order.id == id }), work.order.keepsInputOpen else {
      return
    }
    if let bytes { work.add(bytes) } else { work.input.append(.end) }
    feed(work)
  }

  func cancel(_ id: String) {
    for work in works where work.order.id == id { end(work, with: MachineExit.cancelled) }
  }

  func cancelAll(of owner: String) {
    for work in works where work.order.owner == owner { end(work, with: MachineExit.cancelled) }
  }

  /// Does something with the machine that takes a while, so not on the main thread.
  func visit<Value: Sendable>(
    _ action: @escaping @Sendable (any Machine) throws -> Value
  ) async throws -> Value {
    visits += 1
    defer {
      visits -= 1
      rest()
    }
    if state != .ready {
      try await withCheckedThrowingContinuation { turn in
        visitors.append(turn)
        goOn()
      }
    }
    let machine = machine
    return try await Task.detached { try action(machine) }.value
  }

  private func startWaiting() {
    // Also for those who wait until another command is over.
    for work in waiting where work.limit == nil {
      work.limit = after(work.order.limitSeconds) { [weak work] room in
        if let work { room.end(work, with: MachineExit.timedOut) }
      }
    }
    while state == .ready, running.count < Self.mostAtOnce, let work = waiting.first {
      do {
        let id = try begin(work.order.what)
        waiting.removeFirst()
        work.machineId = id
        running[id] = work
        feed(work)
      } catch MachineFailure.busy where !running.isEmpty {
        // It has its turn when another one is over.
        break
      } catch MachineFailure.notFound {
        waiting.removeFirst()
        work.finish(.success(MachineExit.notFound))
      } catch MachineFailure.notReady {
        waiting.removeFirst()
        let message = "There is no Linux on the disk of the machine"
        work.finish(.failure(NativeError(code: "missing", message: message, details: nil)))
      } catch {
        waiting.removeFirst()
        let message = "The machine does not take a command: \(error)"
        work.finish(.failure(NativeError(code: "failed", message: message, details: nil)))
      }
    }
    rest()
  }

  private func begin(_ what: MachineOrder.What) throws -> UInt32 {
    switch what {
    case .run(let command): return try machine.run(command)
    case .install(let archive, let version, let packages):
      return try machine.install(archive: archive, version: version, packages: packages)
    }
  }

  /// Ends it and everything it started. The first reason counts.
  private func end(_ work: MachineWork, with code: Int32) {
    guard work.forced == nil else { return }
    work.forced = code
    work.limit?.cancel()
    guard let id = work.machineId else {
      waiting.removeAll { $0 === work }
      work.finish(.success(code))
      rest()
      return
    }
    do {
      try machine.kill(id)
    } catch {
      Log.system.error("A command could not be ended: \(error)")
    }
    // Whoever wanted its end does not wait for a machine that hangs.
    work.limit = after(Self.graceSeconds) { $0.finish(id, code) }
  }

  private func finish(_ id: UInt32, _ code: Int32) {
    guard let work = running.removeValue(forKey: id) else { return }
    work.finish(.success(code), wasCutAtEnd: work.forced != nil)
    startWaiting()
  }

  /// Hands over as much of the input as the machine takes now.
  private func feed(_ work: MachineWork) {
    guard let id = work.machineId, work.feeding == nil else { return }
    while let next = work.input.first {
      do {
        switch next {
        case .bytes(let bytes): try machine.write(bytes, to: id)
        case .end: try machine.closeInput(of: id)
        }
        work.input.removeFirst()
      } catch MachineFailure.busy {
        work.feeding = after(Self.feedSeconds) { [weak work] room in
          work?.feeding = nil
          if let work { room.feed(work) }
        }
        return
      } catch {
        // The reader is gone, which is normal: `head -1` does not read everything.
        work.input = []
      }
    }
  }

  // MARK: The life of the machine

  /// Ends what still runs, as if somebody had cancelled it, and returns when everything is on the disk.
  func turnOff() async {
    guard state != .off else { return }
    if state != .stopping { stop() }
    await withCheckedContinuation { stopping.append($0) }
  }

  /// iOS wants memory back. Whoever uses the machine keeps it.
  func memoryIsLow() {
    if state == .ready, isUnused, machine.processes == 0 { stop() }
  }

  private var isUnused: Bool { waiting.isEmpty && running.isEmpty && visits == 0 }

  /// Does the next thing that somebody waits for.
  private func goOn() {
    switch state {
    case .off: start()
    case .ready: startWaiting()
    // It goes on when that is over.
    case .starting, .stopping: break
    }
  }

  private func start() {
    guard let disk else { return lose("There is no disk") }
    generation += 1
    let current = generation
    state = .starting
    let setup = MachineSetup(
      disk: disk, diskBytes: SystemImage.diskBytes, memoryMiB: memoryMiB())
    do {
      try machine.start(setup) { [weak self] event in
        guard let self else { return }
        // In order, and never within the call that caused it.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.heard(event, from: current) } }
      }
    } catch {
      return lose("The machine cannot start: \(error)")
    }
    clock = after(Self.startSeconds) { $0.stop(because: "The machine did not get ready in time") }
  }

  private func heard(_ event: MachineEvent, from generation: Int) {
    guard generation == self.generation else { return }
    switch event {
    case .ready:
      guard state == .starting else { return }
      state = .ready
      clock?.cancel()
      let visitors = self.visitors
      self.visitors = []
      for visitor in visitors { visitor.resume() }
      startWaiting()
    case .failed(let why): lose("The machine has stopped: \(why)")
    case .output(let id, let bytes): running[id]?.takeOutput(bytes)
    case .ended(let id, let code): finish(id, code)
    }
  }

  /// Waits for the next command. The machine must not take power for nothing.
  private func rest() {
    guard state == .ready else { return }
    clock?.cancel()
    guard isUnused else { return }
    setBackground(machine.processes)
    clock =
      backgroundProcesses > 0
      ? after(Self.lookSeconds) { $0.rest() }
      : after(Self.idleSeconds) { $0.stop() }
  }

  /// The machine is gone by itself. Nobody knows what the commands in it have done.
  private func lose(_ why: String) {
    Log.system.error("\(why)")
    state = .off
    release(.failure(NativeError(code: "failed", message: why, details: nil)))
  }

  /// - Parameter failure: what went wrong. Without it the commands count as cancelled.
  private func stop(because failure: String? = nil) {
    state = .stopping
    if let failure {
      release(.failure(NativeError(code: "failed", message: failure, details: nil)))
    } else {
      release(.success(MachineExit.cancelled))
    }
    let machine = machine
    // It waits until everything is on the disk.
    DispatchQueue.global(qos: .userInitiated).async {
      machine.stop()
      DispatchQueue.main.async { MainActor.assumeIsolated { self.didStop() } }
    }
  }

  private func didStop() {
    state = .off
    let others = stopping
    stopping = []
    for other in others { other.resume() }
    // Somebody came in the meantime.
    if !waiting.isEmpty || !visitors.isEmpty { start() }
  }

  /// Sends everybody away who is here.
  private func release(_ result: Result<Int32, any Error>) {
    generation += 1
    clock?.cancel()
    let (works, visitors) = (self.works, self.visitors)
    waiting = []
    running = [:]
    self.visitors = []
    for work in works { work.finish(result, wasCutAtEnd: true) }
    for visitor in visitors {
      let stopped = NativeError(code: "cancelled", message: "The machine was stopped", details: nil)
      visitor.resume(with: result.flatMap { _ in .failure(stopped) })
    }
    setBackground(0)
  }

  private func setBackground(_ count: Int) {
    guard count != backgroundProcesses else { return }
    backgroundProcesses = count
    onBackgroundChanged?()
  }

  private func after(
    _ seconds: Double, _ action: @escaping @MainActor (MachineRoom) -> Void
  ) -> Task<Void, Never> {
    Task { [weak self, time] in
      do { try await time.sleep(seconds: seconds) } catch { return }
      if let self, !Task.isCancelled { action(self) }
    }
  }
}
