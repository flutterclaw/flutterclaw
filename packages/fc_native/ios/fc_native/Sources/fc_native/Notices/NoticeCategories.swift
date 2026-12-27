import UserNotifications

/// Keeps the categories of our notices registered next to those of plugins.
///
/// iOS only knows how to replace all of them at once, so the change is made by one owner, one
/// after the other.
@MainActor
final class NoticeCategories {
  /// More of our own than this are thinned out to those that a visible notice uses.
  private static var limit: Int { 40 }

  private let center: UNUserNotificationCenter
  private var known: Set<String> = []
  private var last: Task<Void, Never>?

  init(center: UNUserNotificationCenter) {
    self.center = center
  }

  /// Returns when notices may use `category`.
  func register(_ category: NoticeCategory) async {
    guard !known.contains(category.identifier) else { return }
    let previous = last
    let task = Task {
      await previous?.value
      await add(category)
    }
    last = task
    await task.value
  }

  private func add(_ category: NoticeCategory) async {
    var all = await center.notificationCategories()
    if !all.contains(where: { $0.identifier == category.identifier }) {
      let ours = all.filter { $0.identifier.hasPrefix(NoticeCategory.prefix) }
      if ours.count >= Self.limit {
        let used = Set(
          await center.deliveredNotifications().map(\.request.content.categoryIdentifier))
        all.subtract(ours.filter { !used.contains($0.identifier) })
        known.formIntersection(used)
      }
      all.insert(category.category)
      center.setNotificationCategories(all)
    }
    known.insert(category.identifier)
  }
}
