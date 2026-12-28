import SwiftUI
import UserNotifications

/// One share, from the moment the sheet opens until it is in the inbox of the app.
@MainActor
final class ShareModel: ObservableObject {
  enum Phase: Equatable {
    case editing, sending

    /// Kept for the app. Shown when no notification can lead there.
    case saved
    case failed
  }

  @Published var comment = ""
  @Published var agentId: String?
  @Published private(set) var phase = Phase.editing {
    didSet { onPhase?(phase) }
  }

  var onPhase: ((Phase) -> Void)?

  /// Nil while the other app still hands over.
  @Published private(set) var content: ShareItems.Content?

  let agents: [Directory.Agent]

  private let inbox = ShareInbox.shared
  private let onClose: (_ isSent: Bool) -> Void
  private var draft: URL?
  private var loading: Task<Void, Never>?

  init(items: ShareItems, agentId: String?, onClose: @escaping (_ isSent: Bool) -> Void) {
    self.onClose = onClose
    agents = Directory.current.agents
    self.agentId = agents.first { $0.id == agentId }?.id ?? agents.first?.id
    guard let inbox else {
      Log.shared.error("The share sheet has no app group to put anything into")
      phase = .failed
      return
    }
    do {
      let draft = try inbox.begin()
      self.draft = draft
      loading = Task { [weak self] in
        let content = await items.load(into: draft)
        guard !Task.isCancelled else { return }
        self?.content = content
      }
    } catch {
      Log.shared.error("Cannot begin a share: \(error)")
      phase = .failed
    }
  }

  var agent: Directory.Agent? { agents.first { $0.id == agentId } }

  /// The user may send at once: what is still on its way is waited for, which can take minutes when
  /// it comes from the cloud.
  var canSend: Bool {
    guard phase == .editing else { return false }
    guard let content else { return true }
    return !content.isEmpty || !comment.isEmpty
  }

  func send() {
    guard canSend, let inbox, let draft else { return }
    let isKnown = content != nil
    phase = .sending
    let end = Self.stayAwake()
    Task {
      defer { end() }
      await loading?.value
      // Cancelled in the meantime.
      guard self.draft != nil else { return }
      guard let content, !(content.isEmpty && comment.isEmpty) else {
        fail()
        return
      }
      // Nobody saw yet that a part is missing.
      guard isKnown || content.failures == 0 else {
        phase = .editing
        return
      }
      do {
        try inbox.commit(ticket(content), in: draft)
        self.draft = nil
      } catch {
        Log.shared.error("Cannot hand over a share: \(error)")
        fail()
        return
      }
      if await announce() {
        onClose(true)
      } else {
        phase = .saved
      }
    }
  }

  func close() {
    // It is in the inbox already, and the sheet closes in a moment.
    guard phase != .sending || draft != nil else { return }
    loading?.cancel()
    if let draft { inbox?.discard(draft) }
    draft = nil
    onClose(phase == .saved)
  }

  /// The system stops an extension soon after the user leaves the other app, also in the middle of
  /// a film. This asks for the seconds it needs to finish. Call the result at the end.
  private static func stayAwake() -> () -> Void {
    let isDone = DispatchSemaphore(value: 0)
    ProcessInfo.processInfo.performExpiringActivity(withReason: "Share") { @Sendable isExpired in
      // The time lasts as long as this does not return. Then it is called again, or at once when
      // there is none.
      if isExpired { isDone.signal() } else { isDone.wait() }
    }
    return { isDone.signal() }
  }

  private func fail() {
    if let draft { inbox?.discard(draft) }
    draft = nil
    phase = .failed
  }

  private func ticket(_ content: ShareItems.Content) -> ShareTicket {
    // One link has its own place. More than one, or a link next to a text, are a text.
    let link = content.links.count == 1 ? content.links.first?.absoluteString : nil
    let links = link == nil ? content.links.map(\.absoluteString) : []
    let texts = ([comment] + content.texts + links)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return ShareTicket(
      agentId: agentId,
      text: texts.isEmpty ? nil : texts.joined(separator: "\n\n"),
      link: link,
      files: content.files
    )
  }

  /// iOS does not let a share sheet open its app, so a notification leads there. False when the
  /// user does not allow notifications.
  private func announce() async -> Bool {
    let center = UNUserNotificationCenter.current()
    guard await center.notificationSettings().authorizationStatus == .authorized else {
      return false
    }
    let notice = UNMutableNotificationContent()
    notice.title = agent?.name ?? "FlutterClaw"
    notice.body = String(localized: "Tap to send what you shared.")
    let request = UNNotificationRequest(
      identifier: ShareInbox.notificationId, content: notice, trigger: nil)
    do {
      try await center.add(request)
      return true
    } catch {
      Log.shared.error("Cannot lead to the app: \(error)")
      return false
    }
  }
}
