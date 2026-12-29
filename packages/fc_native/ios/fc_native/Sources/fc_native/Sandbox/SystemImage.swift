import Foundation

/// A file on a server that must have exactly this size and content.
struct RemoteFile: Sendable {
  let url: URL
  let size: Int64
  let sha256: String

  var name: String { url.lastPathComponent }
}

/// The Linux system: the official root file system of Alpine for the processor that the machine plays,
/// and what is added to it from Alpine's repository, whose packages `apk` checks against the keys in the
/// root file system.
struct SystemImage: Sendable {
  /// Changes with the archive and with `packages`.
  let version: String
  let archive: RemoteFile
  let packages: [String]

  /// What the packages add to the size of `archive`, with those that `apk` adds by itself such as
  /// `python3-pycache-pyc0`. Measured when the version was chosen.
  let packagesSize: Int64

  var downloadSize: Int64 { archive.size + packagesSize }

  /// Room for the system, the archive and what a first session is likely to add.
  static let neededBytes: Int64 = 300 << 20

  /// What a system can grow to. The file has holes: it takes only what is written.
  static let diskBytes: UInt64 = 8 << 30

  /// Alpine and its packages are those of Android, see `SystemImage.kt`.
  static let current = SystemImage(
    version: "3.25.1-r1",
    archive: RemoteFile(
      url: URL(
        string: "https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/riscv64/"
          + "alpine-minirootfs-3.25.1-riscv64.tar.gz")!,
      size: 3_469_762,
      sha256: "a063c755016f21902d3fee36674737e9dffd2008b610eeefe59221512c93cd72"),
    packages: [
      "bash", "coreutils", "findutils", "grep", "sed", "gawk", "diffutils", "tar", "gzip", "xz",
      "unzip", "curl", "ca-certificates", "git", "ripgrep", "python3", "jq", "procps-ng", "tzdata",
    ],
    packagesSize: 27_503_300)

  /// The memory of the machine, which counts as memory of the app. iOS ends an app that takes too much,
  /// so a phone with much of it gives more, but only what is free now.
  ///
  /// - Parameter available: what the app may still take. 0 when the system does not say.
  static func memoryMiB(physical: UInt64, available: UInt64) -> UInt32 {
    // A phone keeps some for itself: one with 8 GB says it has 7.5.
    for (gigabytes, memory) in [(11, 1024), (7, 512)] as [(UInt64, UInt32)] {
      let isFree = available == 0 || available >= 3 * UInt64(memory) << 20
      if physical >= gigabytes << 30, isFree { return memory }
    }
    return 256
  }
}
