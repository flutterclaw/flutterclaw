import Foundation

/// The files of the machine that come with the app, see `Machine/README.md`.
struct MachineFiles: Sendable {
  let kernel: URL
  let initrd: URL

  /// Nil when this build came without them.
  init?(folder: URL? = Bundle.module.url(forResource: "Machine", withExtension: nil)) {
    func file(_ name: String) -> URL? {
      guard let file = folder?.appendingPathComponent(name, isDirectory: false) else { return nil }
      return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    guard let kernel = file("kernel"), let initrd = file("initrd") else { return nil }
    self.kernel = kernel
    self.initrd = initrd
  }
}
