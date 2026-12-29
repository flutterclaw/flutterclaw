import Foundation

/// The contract of notices for one engine. Everything that outlives the engine is in `FcNative`.
@MainActor
final class NoticesApi: @preconcurrency NoticesHostApi {
  private let native: FcNative

  init(_ native: FcNative) {
    self.native = native
  }

  func events() -> AsyncThrowingStream<any NoticeEvent, any Error> {
    native.noticeEvents.stream()
  }

  func confirm(receipt: String) { native.noticeEvents.confirm(receipt) }

  /// iOS has one switch for all notifications of an app, not one per topic.
  func setTopics(texts: [NoticeTopicText]) {}

  func isTopicOff(topic: NoticeTopic) -> Bool { false }

  func permission() async -> NoticePermission {
    await native.noticeCenter.permission()
  }

  func requestPermission() async throws -> NoticePermission {
    try await NativeError.wrap { try await native.noticeCenter.requestPermission() }
  }

  func show(notice: NoticeSpec) async throws {
    try await NativeError.wrap { try await native.noticeCenter.show(notice) }
  }

  func dismiss(id: String) {
    native.noticeCenter.dismiss(id)
  }

  func dismissThread(threadId: String) {
    native.noticeCenter.dismissThread(threadId)
  }

  func setBadge(count: Int64) {
    native.noticeCenter.setBadge(Int(count))
  }

  func remind(reminder: ReminderSpec) async throws {
    try await NativeError.wrap { try await native.timedNotices.remind(reminder) }
  }

  func reminders() async -> [KeptReminder] {
    await native.timedNotices.all()
  }

  func forgetReminder(id: String) async {
    await native.timedNotices.forget(id)
  }

  func areRemindersExact() -> Bool { true }

  func showRun(run: RunSpec) async -> Bool {
    await native.runs?.show(run) ?? false
  }

  func endRun(run: RunSpec, lingerSeconds: Int64) async {
    await native.runs?.end(run, linger: TimeInterval(lingerSeconds))
  }

  func clearRuns() async {
    if #available(iOS 16.1, *) { await RunsOfVersion1.end() }
    await native.runs?.clear()
  }
}
