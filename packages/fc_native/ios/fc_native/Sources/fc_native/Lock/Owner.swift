import LocalAuthentication
import UIKit

/// Recognizes the owner of the phone, always with the passcode as the way out.
@MainActor
final class Owner {
  /// The system closes its question when nobody holds this any more.
  private var context: LAContext?

  func kind() -> NativeLockKind {
    let context = LAContext()
    var error: NSError?
    if !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error),
      let error, Self.meaning(error) == .noLock
    {
      return .none
    }
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
      return .code
    }
    return Self.kind(context.biometryType)
  }

  func unlock(_ reason: String) async throws -> NativeUnlock {
    guard UIApplication.shared.applicationState != .background else {
      throw NativeError(
        code: "background", message: "The app is not on the screen", details: nil)
    }
    let context = LAContext()
    self.context = context
    defer { if self.context === context { self.context = nil } }
    return await withCheckedContinuation { answer in
      context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { isOwner, error in
        answer.resume(returning: isOwner ? .yes : error.map(Self.meaning) ?? .refused)
      }
    }
  }

  nonisolated static func kind(_ biometry: LABiometryType) -> NativeLockKind {
    if #available(iOS 17.0, *), biometry == .opticID { return .optic }
    switch biometry {
    case .faceID: return .face
    case .touchID: return .touch
    case .none: return .code
    default: return .other
    }
  }

  /// What an error says about the person.
  nonisolated static func meaning(_ error: any Error) -> NativeUnlock {
    switch (error as? LAError)?.code {
    case .passcodeNotSet: return .noLock
    case .userCancel, .appCancel, .systemCancel: return .cancelled
    default: return .refused
    }
  }
}
