import Intents
import UIKit
import UserNotifications

/// The notifications of the app: shows and removes them and hears what the user does with them.
@MainActor
final class NoticeCenter: NSObject {
  /// Runs before a record is sent when the app was woken for it.
  var onWoken: (() -> Void)?

  private let center: UNUserNotificationCenter
  private let events: NoticeEvents
  private let categories: NoticeCategories
  private var expiries: [String: Task<Void, Never>] = [:]

  private var queue = NoticeQueue()

  init(events: NoticeEvents, center: UNUserNotificationCenter = .current()) {
    self.events = events
    self.center = center
    categories = NoticeCategories(center: center)
  }

  /// Must run before the app finished launching, or iOS drops the button that launched it.
  func install() { center.delegate = self }

  // MARK: Permission

  func permission() async -> NoticePermission {
    switch await center.notificationSettings().authorizationStatus {
    case .authorized, .provisional, .ephemeral: return .granted
    case .denied: return .denied
    case .notDetermined: return .notDetermined
    @unknown default: return .denied
    }
  }

  func requestPermission() async throws -> NoticePermission {
    _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
    return await permission()
  }

  // MARK: Showing

  func show(_ notice: NoticeSpec) async throws {
    let call = queue.begin(notice.id, threadId: notice.threadId)
    defer { queue.end(notice.id, call) }
    guard await permission() == .granted else {
      throw NativeError(code: "permission", message: "Notifications are off", details: nil)
    }
    await categories.register(NoticeCategory(notice))
    let content = await signed(NoticeContent.make(notice), notice)
    let request = UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
    guard queue.fate(of: notice.id, call) == .current else { return }
    try await center.add(request)
    switch queue.fate(of: notice.id, call) {
    case .current: break
    case .replaced: return
    case .dismissed: return dismiss(notice.id)
    }
    expiries.removeValue(forKey: notice.id)?.cancel()
    if let seconds = notice.expiresInSeconds { expire(notice.id, after: TimeInterval(seconds)) }
  }

  /// Puts the agent and its picture where a messenger shows the sender.
  private func signed(
    _ content: UNMutableNotificationContent, _ notice: NoticeSpec
  ) async -> UNNotificationContent {
    guard let agent = notice.agent else { return content }
    // The name of the sender takes the place of the title.
    if notice.title != agent.name { content.subtitle = notice.title }
    let intent = AgentMessage.incoming(from: agent, conversationId: notice.threadId ?? agent.id)
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .incoming
    interaction.groupIdentifier = agent.id
    do {
      try await interaction.donate()
      return try content.updating(from: intent)
    } catch {
      // A plain notification says the same without the picture.
      Log.notices.error("Cannot show the agent as the sender: \(error)")
      content.subtitle = ""
      return content
    }
  }

  func dismiss(_ id: String) {
    queue.dismiss(id)
    expiries.removeValue(forKey: id)?.cancel()
    center.removePendingNotificationRequests(withIdentifiers: [id])
    center.removeDeliveredNotifications(withIdentifiers: [id])
  }

  func dismissThread(_ threadId: String) {
    queue.dismissThread(threadId)
    Task {
      let ids = await center.deliveredNotifications()
        .filter { $0.request.content.threadIdentifier == threadId }
        .map(\.request.identifier)
      for id in ids { dismiss(id) }
    }
  }

  func setBadge(_ count: Int) {
    if #available(iOS 16.0, *) {
      center.setBadgeCount(max(0, count)) { error in
        if let error { Log.notices.error("Cannot set the badge: \(error)") }
      }
    } else {
      UIApplication.shared.applicationIconBadgeNumber = max(0, count)
    }
  }

  // MARK: Expiry

  /// Removes what expired while the app did not run. iOS cannot do it by itself.
  func removeExpired(now: Date = Date()) {
    Task {
      for notification in await center.deliveredNotifications() {
        let request = notification.request
        guard let expiresAt = NoticeContent.Info(request.content.userInfo)?.expiresAt else {
          continue
        }
        if expiresAt <= now {
          dismiss(request.identifier)
        } else if expiries[request.identifier] == nil {
          expire(request.identifier, after: expiresAt.timeIntervalSince(now))
        }
      }
    }
  }

  private func expire(_ id: String, after seconds: TimeInterval) {
    expiries[id] = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: UInt64(min(max(0, seconds), 604_800) * 1_000_000_000))
      } catch {
        return
      }
      self?.dismiss(id)
    }
  }
}

// MARK: What the user does

extension NoticeCenter: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    nonisolated(unsafe) let response = response
    nonisolated(unsafe) let completionHandler = completionHandler
    onMain {
      // The one of the share sheet only opens the app, which looks into the inbox by itself.
      if let record = Self.record(of: response) { self.received(record) }
      completionHandler()
    }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler:
      @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // Dart does not show a notice about what is on the screen anyway.
    completionHandler([.banner, .list, .sound, .badge])
  }

  private func received(_ record: NoticeRecord) {
    expiries.removeValue(forKey: record.id)?.cancel()
    onWoken?()
    events.send(record)
  }

  /// Nil for the notification of the share sheet.
  private static func record(of response: UNNotificationResponse) -> NoticeRecord? {
    guard let info = NoticeContent.Info(response.notification.request.content.userInfo) else {
      return nil
    }
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier
      || response.actionIdentifier.hasPrefix(NoticeCategory.opening)
    {
      return NoticeRecord(kind: .opened, id: info.id, payload: info.payload)
    }
    return NoticeRecord(
      kind: .pressed,
      id: info.id,
      buttonId: response.actionIdentifier,
      text: (response as? UNTextInputNotificationResponse)?.userText,
      payload: info.payload
    )
  }
}
