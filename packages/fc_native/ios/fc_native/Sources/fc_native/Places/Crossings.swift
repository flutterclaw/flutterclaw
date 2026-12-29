import Foundation

/// A border that was crossed, in a form that can wait on disk.
struct CrossingRecord: Codable, Equatable {
  var placeId: String
  var isInside: Bool
  var atMillis: Int64

  /// Names the crossing until Dart confirms it.
  var receipt = ""

  /// How often Dart got it.
  var handed = 0

  var event: NativeCrossing {
    NativeCrossing(receipt: receipt, placeId: placeId, isInside: isInside, atMillis: atMillis)
  }
}

/// Crossings on their way to Dart. iOS tells each once, often to a process that it ends again soon,
/// so they stay on disk until Dart has stored them.
@MainActor
final class Crossings {
  /// What cannot be finished this often may be what ends the app each time.
  private static var mostHanded: Int { 3 }

  let hub = EventHub<NativeCrossing>()
  private let journal: EventJournal<CrossingRecord>

  init(journal: EventJournal<CrossingRecord>) {
    self.journal = journal
  }

  func send(_ record: CrossingRecord) {
    let kept = journal.append { name in
      var record = record
      record.receipt = name
      record.handed = hub.isListening ? 1 : 0
      return record
    }
    if hub.isListening { hub.send(kept.record.event) }
  }

  func stream() -> AsyncThrowingStream<NativeCrossing, any Error> {
    let stream = hub.stream()
    for entry in journal.entries() {
      var record = entry.record
      record.handed += 1
      guard record.handed <= Self.mostHanded else {
        Log.shared.error("Gave up on a crossing")
        journal.remove(entry.name)
        continue
      }
      journal.write(record, as: entry.name)
      hub.send(record.event)
    }
    return stream
  }

  func confirm(_ receipt: String) {
    guard !receipt.isEmpty else { return }
    journal.remove(receipt)
  }
}
