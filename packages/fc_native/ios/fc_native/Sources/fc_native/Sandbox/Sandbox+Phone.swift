import Foundation
import os

extension Sandbox {
  /// With the places of this app, and the machine if this build has it.
  static func ofThisPhone() -> Sandbox {
    let manager = FileManager.default
    func folder(_ directory: FileManager.SearchPathDirectory) -> URL {
      manager.urls(for: directory, in: .userDomainMask)[0]
    }
    let room = MachineRoom(machine: machine) {
      SystemImage.memoryMiB(
        physical: ProcessInfo.processInfo.physicalMemory,
        available: UInt64(max(0, os_proc_available_memory())))
    }
    return Sandbox(
      room: room,
      files: SandboxFiles(base: FcNative.folder.appendingPathComponent("linux", isDirectory: true)),
      old: OldSandbox(
        folder: folder(.documentDirectory).appendingPathComponent("sandbox", isDirectory: true)),
      shared: SharedDirectories(
        roots: [folder(.applicationSupportDirectory), folder(.cachesDirectory)],
        hidden: FcNative.folder),
      freeBytes: {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let values = try? home.resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey
        ])
        return values?.volumeAvailableCapacityForImportantUsage
      })
  }

  private static var machine: any Machine {
    #if canImport(FcVm)
      return LinkedMachine()
    #else
      return NoMachine()
    #endif
  }
}
