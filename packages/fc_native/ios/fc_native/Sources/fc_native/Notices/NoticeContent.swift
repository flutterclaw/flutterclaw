import Foundation
import UserNotifications

/// How a notice looks and how loud it is.
enum NoticeContent {
  /// What comes back with every event about a notice.
  struct Info: Equatable {
    let id: String
    let payload: String

    /// Nobody can answer the notice after this moment.
    let expiresAt: Date?

    private static let idKey = "fc_id"
    private static let payloadKey = "fc_payload"
    private static let expiryKey = "fc_expires"

    init(id: String, payload: String, expiresAt: Date?) {
      self.id = id
      self.payload = payload
      self.expiresAt = expiresAt
    }

    /// Nil for the notification of the share sheet.
    init?(_ userInfo: [AnyHashable: Any]) {
      guard let id = userInfo[Self.idKey] as? String else { return nil }
      self.id = id
      payload = userInfo[Self.payloadKey] as? String ?? ""
      expiresAt = (userInfo[Self.expiryKey] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    var userInfo: [AnyHashable: Any] {
      var info: [AnyHashable: Any] = [Self.idKey: id, Self.payloadKey: payload]
      if let expiresAt { info[Self.expiryKey] = expiresAt.timeIntervalSince1970 }
      return info
    }
  }

  static func make(_ notice: NoticeSpec, now: Date = Date()) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.body
    content.threadIdentifier = notice.threadId ?? ""
    content.categoryIdentifier = NoticeCategory(notice).identifier
    content.sound = notice.isSilent ? nil : .default
    content.interruptionLevel = level(of: notice)
    content.relevanceScore = relevance(of: notice.topic)
    let expiresAt = notice.expiresInSeconds.map { now.addingTimeInterval(TimeInterval($0)) }
    content.userInfo =
      Info(id: notice.id, payload: notice.payload, expiresAt: expiresAt).userInfo
    return content
  }

  /// Only what an agent waits for, or the user, may break through a Focus.
  static func level(of notice: NoticeSpec) -> UNNotificationInterruptionLevel {
    if notice.isSilent { return .passive }
    switch notice.topic {
    case .approvals, .questions, .reminders: return .timeSensitive
    case .replies, .routines, .problems: return .active
    case .status: return .passive
    }
  }

  /// Decides which one is on top of the summary.
  private static func relevance(of topic: NoticeTopic) -> Double {
    switch topic {
    case .approvals: return 1
    case .questions, .reminders: return 0.9
    case .replies: return 0.6
    case .problems: return 0.5
    case .routines: return 0.4
    case .status: return 0.1
    }
  }
}
