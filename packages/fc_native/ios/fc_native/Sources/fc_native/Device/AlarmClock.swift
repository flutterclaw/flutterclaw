import Foundation

/// The alarms and timers of the phone, as far as iOS lets an app set them.
@MainActor
protocol AlarmClock: AnyObject {
  var permission: DevicePermission { get }

  func requestPermission() async throws -> DevicePermission
  func set(_ alarm: ClockAlarm) async throws -> String
  func startTimer(seconds: Int64, label: String) async throws -> String
  func alarms() throws -> [ClockAlarm]
  func cancel(_ id: String) throws
}

enum AlarmClocks {
  /// Nil before iOS 26.1, which has no way for an app to ring the phone.
  @MainActor
  static func make() -> (any AlarmClock)? {
    if #available(iOS 26.1, *) { return SystemAlarmClock() }
    return nil
  }
}

/// What we remember about our alarms: the system gives back when one rings, but not its name.
struct AlarmBook {
  private let folder: URL
  private let file: SharedFile<[String: String]>

  init(folder: URL) {
    self.folder = folder
    file = SharedFile("alarms.json", in: folder)
  }

  func label(of id: String) -> String { file.read()?[id] ?? "" }

  /// Notes a new alarm and forgets those that are gone.
  func add(_ id: String, label: String, keeping known: Set<String>) throws {
    var labels = (file.read() ?? [:]).filter { known.contains($0.key) }
    labels[id] = label
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try file.write(labels)
  }
}
