import Foundation

/// Events that must survive the process, one small file each.
///
/// iOS wakes the app for a button of a notification and may end it again before Dart runs, or while
/// the answer is on its way. What the user pressed is on disk by then.
@MainActor
final class EventJournal<Record: Codable> {
  struct Entry {
    let name: String
    let record: Record
  }

  private let folder: URL
  private var lastMillis: Int64 = 0
  private var lastNumber: Int64 = 0

  init(folder: URL) {
    self.folder = folder
  }

  /// Returns the name under which `make` is kept, which it gets as well.
  func append(_ make: (_ name: String) -> Record) -> Entry {
    let name = nextName()
    let entry = Entry(name: name, record: make(name))
    write(entry.record, as: name)
    return entry
  }

  func write(_ record: Record, as name: String) {
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try JSONEncoder().encode(record).write(
        to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      Log.shared.error("Cannot keep an event: \(error)")
    }
  }

  func remove(_ name: String) {
    // It may be gone already, and a name is no way out of the folder.
    guard !name.contains("/"), FileManager.default.fileExists(atPath: file(name).path) else {
      return
    }
    do {
      try FileManager.default.removeItem(at: file(name))
    } catch {
      Log.shared.error("Cannot forget an event: \(error)")
    }
  }

  /// Everything that is kept, in the order it happened.
  func entries() -> [Entry] {
    let manager = FileManager.default
    guard manager.fileExists(atPath: folder.path) else { return [] }
    let names: [String]
    do {
      names = try manager.contentsOfDirectory(atPath: folder.path)
    } catch {
      Log.shared.error("Cannot list the kept events: \(error)")
      return []
    }
    return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name in
      let data: Data
      do {
        data = try Data(contentsOf: file(name))
      } catch {
        // Nothing can be read before the phone is unlocked for the first time. It is still there then.
        Log.shared.error("Cannot read a kept event yet: \(error)")
        return nil
      }
      do {
        return Entry(name: name, record: try JSONDecoder().decode(Record.self, from: data))
      } catch {
        Log.shared.error("Cannot understand a kept event: \(error)")
        remove(name)
        return nil
      }
    }
  }

  private func file(_ name: String) -> URL {
    folder.appendingPathComponent(name, isDirectory: false)
  }

  /// Sorts by time, also across processes, within one millisecond and when the clock is set back.
  private func nextName() -> String {
    lastMillis = max(lastMillis, Int64(Date().timeIntervalSince1970 * 1000))
    lastNumber += 1
    // Not %d, which reads 32 bits: a time in milliseconds has more and would turn negative.
    return String(format: "%015lld-%06lld.json", lastMillis, lastNumber)
  }
}
