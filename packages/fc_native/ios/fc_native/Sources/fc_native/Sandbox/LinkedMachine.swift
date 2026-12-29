#if canImport(FcVm)
  import FcVm
  import Foundation

  /// The machine that is compiled into the app, behind `fcvm.h`. An interpreter: no code is made while the
  /// app runs.
  final class LinkedMachine: Machine, @unchecked Sendable {
    /// Lives as long as the process, because the engine may call until the very end.
    private final class Listener: @unchecked Sendable {
      private let lock = NSLock()
      private var onEvent: (@Sendable (MachineEvent) -> Void)?

      func set(_ onEvent: @escaping @Sendable (MachineEvent) -> Void) {
        lock.withLock { self.onEvent = onEvent }
      }

      func send(_ event: MachineEvent) {
        lock.withLock { onEvent }?(event)
      }

      static func of(_ context: UnsafeMutableRawPointer?) -> Listener? {
        context.map { Unmanaged<Listener>.fromOpaque($0).takeUnretainedValue() }
      }
    }

    private static let listener = Listener()

    private let files: MachineFiles?

    init(files: MachineFiles? = MachineFiles()) {
      self.files = files
    }

    var isIncluded: Bool { files != nil }

    var processes: Int { Int(fcvm_processes()) }

    func start(_ setup: MachineSetup, onEvent: @escaping @Sendable (MachineEvent) -> Void) throws {
      guard let files else { throw MachineFailure.notFound }
      Self.listener.set(onEvent)
      var listener = fcvm_listener()
      listener.context = Unmanaged.passUnretained(Self.listener).toOpaque()
      listener.state = { context, state, why in
        switch state {
        case FCVM_READY: Listener.of(context)?.send(.ready)
        case FCVM_FAILED:
          Listener.of(context)?.send(.failed(why.map { String(cString: $0) } ?? "no reason"))
        default: break
        }
      }
      listener.output = { context, command, bytes, count in
        guard let bytes, count > 0 else { return }
        Listener.of(context)?.send(.output(command, Data(bytes: bytes, count: count)))
      }
      listener.ended = { context, command, code in
        Listener.of(context)?.send(.ended(command, code))
      }
      listener.note = { _, line in
        guard let line else { return }
        Log.system.info("Machine: \(String(cString: line), privacy: .public)")
      }
      try withPaths(files.kernel, files.initrd, setup.disk) { kernel, initrd, disk in
        var config = fcvm_config()
        config.kernel_path = kernel
        config.initrd_path = initrd
        config.disk_path = disk
        config.disk_bytes = setup.diskBytes
        config.memory_mib = setup.memoryMiB
        try check(fcvm_start(&config, &listener))
      }
    }

    func stop() { fcvm_stop() }

    func installedVersion() throws -> String? {
      var version = [CChar](repeating: 0, count: 128)
      try check(fcvm_installed_version(&version, version.count))
      let text = String(cString: version)
      return text.isEmpty ? nil : text
    }

    func install(archive: URL, version: String, packages: [String]) throws -> UInt32 {
      var id: UInt32 = 0
      try withArray(packages) { packages in
        try check(fcvm_install(archive.path, version, packages, &id))
      }
      return id
    }

    func run(_ command: MachineCommand) throws -> UInt32 {
      var id: UInt32 = 0
      let environment = command.environment.map { "\($0.key)=\($0.value)" }.sorted()
      // The strings have to live until the call is over.
      let mounts = command.mounts.map { (strdup($0.host), strdup($0.guest), $0.isReadOnly) }
      defer {
        for mount in mounts {
          free(mount.0)
          free(mount.1)
        }
      }
      let places = mounts.map { host, guest, isReadOnly in
        fcvm_mount(host_path: host, guest_path: guest, is_read_only: isReadOnly)
      }
      try withArray(command.arguments) { arguments in
        try withArray(environment) { environment in
          try places.withUnsafeBufferPointer { places in
            try command.owner.withCString { owner in
              try withOptional(command.workingDirectory) { directory in
                var order = fcvm_command()
                order.owner = owner
                order.arguments = arguments
                order.environment = environment
                order.working_directory = directory
                order.mounts = places.baseAddress
                order.mount_count = places.count
                try check(fcvm_run(&order, &id))
              }
            }
          }
        }
      }
      return id
    }

    func write(_ bytes: Data, to id: UInt32) throws {
      try bytes.withUnsafeBytes { bytes in
        try check(fcvm_write(id, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
      }
    }

    func closeInput(of id: UInt32) throws { try check(fcvm_close_input(id)) }

    func kill(_ id: UInt32) throws { try check(fcvm_signal(id, SIGKILL)) }

    func forget(_ owner: String) throws { try check(fcvm_forget(owner)) }

    // MARK: -

    private func check(_ result: fcvm_result) throws {
      switch result {
      case FCVM_OK: return
      case FCVM_NOT_READY: throw MachineFailure.notReady
      case FCVM_NOT_FOUND: throw MachineFailure.notFound
      case FCVM_BUSY: throw MachineFailure.busy
      case FCVM_INVALID: throw MachineFailure.invalid
      case FCVM_NO_SPACE: throw MachineFailure.noSpace
      default: throw MachineFailure.system
      }
    }

    private typealias Text = UnsafePointer<CChar>

    private func withPaths(
      _ kernel: URL, _ initrd: URL, _ disk: URL, _ work: (Text, Text, Text) throws -> Void
    ) throws {
      try kernel.path.withCString { kernel in
        try initrd.path.withCString { initrd in
          try disk.path.withCString { disk in try work(kernel, initrd, disk) }
        }
      }
    }

    private func withOptional(_ text: String?, _ work: (Text?) throws -> Void) throws {
      guard let text else { return try work(nil) }
      try text.withCString { try work($0) }
    }

    /// The strings as C wants a list of them, with NULL at the end.
    private func withArray(
      _ texts: [String], _ work: (UnsafePointer<UnsafePointer<CChar>?>) throws -> Void
    ) throws {
      let copies = texts.map { strdup($0) }
      defer { for copy in copies { free(copy) } }
      let list = copies.map { UnsafePointer<CChar>($0) } + [nil]
      try list.withUnsafeBufferPointer { list in
        if let first = list.baseAddress { try work(first) }
      }
    }
  }
#endif
