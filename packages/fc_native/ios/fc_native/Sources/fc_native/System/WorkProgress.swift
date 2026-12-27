/// Progress that always moves and never goes back.
///
/// iOS ends work that seems to stand still. An agent often does not know how long it will take, so
/// each sign of life covers a part of what is left.
struct WorkProgress: Equatable {
  static let total = 1000

  private(set) var completed = 0

  /// `total` is 0 when the length of the work is not known.
  mutating func report(done: Int, total: Int) {
    // The end belongs to `finish`: at the total the system takes the work for finished.
    let limit = Self.total - 1
    let creep = min(limit, completed + max(1, (Self.total - completed) / 25))
    guard total > 0 else {
      completed = creep
      return
    }
    let known = min(1, max(0, Double(done) / Double(total)))
    completed = min(limit, max(creep, Int(known * Double(Self.total))))
  }
}
