import Foundation

/// Something the user did with a notice, in a form that can wait on disk.
struct NoticeRecord: Codable, Equatable {
  enum Kind: String, Codable {
    case opened, pressed, hidden
  }

  var kind: Kind
  var id: String
  var buttonId = ""

  /// What the user typed.
  var text: String?
  var payload = ""

  /// Names a press until Dart confirms it.
  var receipt = ""

  /// How often Dart got it.
  var handed = 0

  var event: any NoticeEvent {
    switch kind {
    case .opened: return NoticeOpened(id: id, payload: payload)
    case .pressed:
      return NoticePressed(
        receipt: receipt, id: id, buttonId: buttonId, text: text, payload: payload)
    case .hidden: return RunHidden(id: id)
    }
  }
}

/// What the user did with notices and runs, on its way to Dart.
///
/// While Dart does not listen, records wait on disk, because the process may end before Dart runs. A
/// pressed button stays there until Dart has done what it says and confirmed it.
@MainActor
final class NoticeEvents {
  /// What cannot be finished this often may be what ends the app each time.
  private static var mostHanded: Int { 3 }

  let hub = EventHub<any NoticeEvent>()
  private let journal: EventJournal<NoticeRecord>

  init(journal: EventJournal<NoticeRecord>) {
    self.journal = journal
  }

  func send(_ record: NoticeRecord) {
    if hub.isListening, record.kind != .pressed {
      hub.send(record.event)
      return
    }
    let kept = journal.append { name in
      var record = record
      record.receipt = name
      record.handed = hub.isListening ? 1 : 0
      return record
    }
    if hub.isListening { hub.send(kept.record.event) }
  }

  func stream() -> AsyncThrowingStream<any NoticeEvent, any Error> {
    let stream = hub.stream()
    for entry in journal.entries() {
      var record = entry.record
      record.handed += 1
      if record.kind == .pressed, record.handed <= Self.mostHanded {
        journal.write(record, as: entry.name)
      } else {
        journal.remove(entry.name)
      }
      guard record.handed <= Self.mostHanded else {
        Log.shared.error("Gave up on a pressed button")
        continue
      }
      hub.send(record.event)
    }
    return stream
  }

  func confirm(_ receipt: String) {
    guard !receipt.isEmpty else { return }
    journal.remove(receipt)
  }
}
