import Foundation

/// The folder that the app shares with its extensions.
///
/// The files next to this one are compiled into the extensions as well as into the app: they are
/// the only code both sides have in common.
public enum AppGroup {
  /// From Info.plist, so that a build with another bundle id needs no change in the code.
  public static let identifier =
    Bundle.main.object(forInfoDictionaryKey: "FCAppGroup") as? String

  /// Nil when the build was signed without the app group. The app works then, without what comes
  /// from its extensions.
  public static var container: URL? {
    guard let identifier else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
  }
}
