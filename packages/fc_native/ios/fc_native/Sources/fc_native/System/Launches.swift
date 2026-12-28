import UIKit
import UserNotifications

/// Everything that opened the app with a purpose, kept until Dart reads it.
@MainActor
final class Launches {
  private let events: EventHub<any SystemEvent>
  private let inbox: ShareInbox?
  private var waiting: [NativeLaunch] = []

  /// The user tapped a run on the lock screen.
  var onRunOpened: ((_ id: String, _ payload: String) -> Void)?

  init(events: EventHub<any SystemEvent>, inbox: ShareInbox? = .shared) {
    self.events = events
    self.inbox = inbox
  }

  /// The first purpose nobody read yet. If there are more, they follow as events: a second one can
  /// only come from outside while Dart was still starting.
  ///
  /// Without a window what was shared goes on waiting for the user.
  func take(isVisible: Bool) -> NativeLaunch? {
    if isVisible { waiting += shares() }
    guard !waiting.isEmpty else { return nil }
    let first = waiting.removeFirst()
    for launch in waiting { events.send(Launched(launch: launch)) }
    waiting = []
    return first
  }

  func open(_ url: URL) {
    handle(LaunchReader.read(url: url, key: LinkKey.current))
  }

  func open(_ link: OpenLink) {
    handle(LaunchReader.read(link))
  }

  func open(_ shortcut: UIApplicationShortcutItem) -> Bool {
    guard let launch = Shortcuts.launch(for: shortcut) else { return false }
    receive(launch)
    return true
  }

  /// Fetches what the share extension left since the last time. Until Dart listens it stays in the
  /// inbox, where it outlives this process, and `take` fetches it.
  func collectShares() {
    guard events.isListening else { return }
    for launch in shares() { receive(launch) }
  }

  private func shares() -> [NativeLaunch] {
    guard let inbox else { return [] }
    inbox.removeAbandonedDrafts()
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("shares", isDirectory: true)
    let tickets = inbox.takeAll(into: folder)
    guard !tickets.isEmpty else { return [] }
    UNUserNotificationCenter.current().removeDeliveredNotifications(
      withIdentifiers: [ShareInbox.notificationId])
    return tickets.map(LaunchReader.read)
  }

  private func handle(_ result: LaunchReader.Result) {
    switch result {
    case .launch(let launch): receive(launch)
    case .run(let id, let payload): onRunOpened?(id, payload)
    }
  }

  private func receive(_ launch: NativeLaunch) {
    // Not before one that still waits for `take`.
    if events.isListening, waiting.isEmpty {
      events.send(Launched(launch: launch))
    } else {
      waiting.append(launch)
    }
  }
}
