/// The contract of the door of the app.
@MainActor
final class LockApi: @preconcurrency LockHostApi {
  private let native: FcNative
  private let owner = Owner()

  init(_ native: FcNative) {
    self.native = native
  }

  func kind() -> NativeLockKind { owner.kind() }

  /// iOS shows the name of the app instead of a title.
  func unlock(title: String, reason: String) async throws -> NativeUnlock {
    try await owner.unlock(reason)
  }

  func absence() -> NativeAbsence? { native.absences.last }

  func setCover(cover: NativeCover?) { native.windowCover.set(cover) }

  func reveal() { native.windowCover.reveal() }
}
