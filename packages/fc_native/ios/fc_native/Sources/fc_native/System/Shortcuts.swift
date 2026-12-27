import UIKit

/// The menu that a long press on the app icon opens.
@MainActor
enum Shortcuts {
  private static var agentKey: String { "agent" }

  /// The system shows the first four.
  static func set(_ shortcuts: [NativeShortcut]) {
    UIApplication.shared.shortcutItems = shortcuts.map { shortcut in
      var info: [String: any NSSecureCoding] = [:]
      if let agentId = shortcut.agentId { info[agentKey] = agentId as NSString }
      return UIApplicationShortcutItem(
        type: type(of: shortcut.kind),
        localizedTitle: shortcut.label,
        localizedSubtitle: nil,
        // The menu only takes symbols and pictures of the app bundle, not one drawn in Dart.
        icon: UIApplicationShortcutIcon(systemImageName: symbol(of: shortcut.kind)),
        userInfo: info
      )
    }
  }

  /// Nil for an entry of an older version of the app.
  static func launch(for item: UIApplicationShortcutItem) -> NativeLaunch? {
    guard let kind = NativeLaunchKind.allCases.first(where: { type(of: $0) == item.type }) else {
      return nil
    }
    return NativeLaunch(kind: kind, files: [], agentId: item.userInfo?[agentKey] as? String)
  }

  private static func type(of kind: NativeLaunchKind) -> String { "ai.flutterclaw.\(kind)" }

  private static func symbol(of kind: NativeLaunchKind) -> String {
    switch kind {
    case .link: return "link"
    case .share: return "square.and.arrow.up"
    case .ask: return "bubble.left"
    case .talk: return "waveform"
    case .chat: return "square.and.pencil"
    case .inbox: return "tray"
    case .routine: return "clock"
    }
  }
}
