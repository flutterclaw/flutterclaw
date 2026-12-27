import OSLog

/// Where this package and the extensions write what went wrong. Never user text, never addresses.
enum Log {
  static let system = Logger(subsystem: "ai.flutterclaw.native", category: "system")
  static let notices = Logger(subsystem: "ai.flutterclaw.native", category: "notices")
  static let device = Logger(subsystem: "ai.flutterclaw.native", category: "device")
  static let shared = Logger(subsystem: "ai.flutterclaw.native", category: "shared")
}
