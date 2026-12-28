import Flutter
import UIKit

/// `UIAlertController` and `UIMenu` for Dart. Works on every version of iOS.
@MainActor
final class SystemDialogs {
  private let channel: FlutterMethodChannel
  weak var container: FcChromeController?

  init(_ messenger: any FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "ai.flutterclaw/design/dialogs", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      nonisolated(unsafe) let call = call
      nonisolated(unsafe) let result = result
      MainActor.assumeIsolated { self?.handle(call, result) ?? result(nil) }
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    if call.method == "close" {
      close()
      return result(nil)
    }
    guard ["alert", "actions", "menu"].contains(call.method) else {
      return result(FlutterMethodNotImplemented)
    }
    let arguments = Payload(call.arguments)
    let reply = Reply(result)
    let kind = call.method
    // UIKit shows nothing while the sheet before is still on its way out, and nobody would answer.
    let way = presenter?.presentedViewController?.transitionCoordinator
    let isLater =
      way?.animate(alongsideTransition: nil) { [weak self] _ in
        Task { @MainActor in self?.show(kind, arguments, reply) ?? reply.send(nil) }
      } ?? false
    if !isLater { show(kind, arguments, reply) }
  }

  private func show(_ kind: String, _ arguments: Payload, _ reply: Reply) {
    guard let presenter else {
      return reply.fail("no_window", "There is no window to show a dialog in")
    }
    switch kind {
    case "alert":
      showAlert(arguments, from: presenter, reply)
    case "actions":
      showActions(arguments, from: presenter, reply)
    default:
      openMenu(arguments, in: presenter, reply)
    }
  }

  /// The view controller on top of everything else.
  private var presenter: UIViewController? {
    var root = container?.viewIfLoaded?.window?.rootViewController
    if root == nil {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
      root = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    }
    while let next = root?.presentedViewController, !next.isBeingDismissed { root = next }
    return root
  }

  /// The one that is open answers that nothing was chosen.
  private func close() {
    guard let presenter, presenter is AnsweringAlert else { return }
    presenter.presentingViewController?.dismiss(animated: false)
  }

  // MARK: - Alerts

  private func showAlert(
    _ arguments: Payload, from presenter: UIViewController, _ reply: Reply
  ) {
    let alert = AnsweringAlert(
      title: arguments.string("title"), message: arguments.string("message"),
      preferredStyle: .alert)
    alert.reply = reply
    let field = arguments.child("field")
    addButtons(arguments.children("buttons"), to: alert) { [weak alert] index in
      ["index": index, "text": alert?.textFields?.first?.text ?? ""]
    }
    if let field { addField(field, to: alert) }
    presenter.present(alert, animated: true)
  }

  private func addButtons(
    _ buttons: [Payload], to alert: AnsweringAlert, answer: @escaping (Int) -> Any
  ) {
    for (index, button) in buttons.enumerated() {
      let style: UIAlertAction.Style =
        switch button.string("role") {
        case "cancel": .cancel
        case "destructive": .destructive
        default: .default
        }
      let action = UIAlertAction(title: button.string("label"), style: style) { [weak alert] _ in
        alert?.reply?.send(answer(index))
      }
      action.isEnabled = button.bool("enabled", or: true)
      alert.addAction(action)
      if button.bool("preferred"), alert.preferredStyle == .alert { alert.preferredAction = action }
    }
  }

  private func addField(_ spec: Payload, to alert: AnsweringAlert) {
    let isRequired = spec.bool("required")
    alert.addTextField { [weak alert] field in
      field.text = spec.string("text")
      field.placeholder = spec.string("hint")
      field.isSecureTextEntry = spec.bool("secret")
      field.clearButtonMode = .whileEditing
      field.returnKeyType = .done
      if spec.bool("secret") {
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
      } else {
        field.autocapitalizationType = .sentences
      }
      guard isRequired, let action = alert?.preferredAction else { return }
      let check = { [weak field, weak action] in
        let text = field?.text ?? ""
        action?.isEnabled = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      }
      check()
      field.addAction(UIAction { _ in check() }, for: .editingChanged)
    }
  }

  // MARK: - Action sheets

  private func showActions(
    _ arguments: Payload, from presenter: UIViewController, _ reply: Reply
  ) {
    let sheet = AnsweringAlert(
      title: arguments.string("title"), message: arguments.string("message"),
      preferredStyle: .actionSheet)
    sheet.reply = reply
    addButtons(arguments.children("buttons"), to: sheet) { $0 }
    // A popover on iPad, and from iOS 26 on it grows out of the button on iPhone too.
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = anchor(arguments, in: presenter.view)
    }
    presenter.present(sheet, animated: true)
  }

  /// Dart measures in the Flutter view, which a sheet of the system may cover with a smaller one.
  private func anchor(_ arguments: Payload, in view: UIView) -> CGRect {
    guard let rect = arguments.rect("anchor") else {
      return CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
    }
    guard let origin = container?.flutter.viewIfLoaded else { return rect }
    return view.convert(rect, from: origin)
  }

  // MARK: - Menus

  private func openMenu(
    _ arguments: Payload, in presenter: UIViewController, _ reply: Reply
  ) {
    guard #available(iOS 17.4, *) else {
      return reply.fail("unavailable", "Menus can be opened from iOS 17.4 on")
    }
    let entries = arguments.children("items").map(ChromeMenuEntry.init)
    let button = MenuButton(frame: anchor(arguments, in: presenter.view))
    button.menu = entries.menu(title: arguments.string("title") ?? "") { path in
      reply.send(path)
    }
    button.onClose = { reply.sendNothingSoon() }
    presenter.view.addSubview(button)
    button.performPrimaryAction()
  }
}

/// Answers Dart exactly once.
@MainActor
final class Reply {
  /// Unsafe only for `deinit`. Everybody who holds this is on the main thread.
  nonisolated(unsafe) private var result: FlutterResult?

  init(_ result: @escaping FlutterResult) { self.result = result }

  /// The window went away with the dialog, and nothing told us.
  deinit { result?(nil) }

  func send(_ value: Any?) {
    result?(value)
    result = nil
  }

  /// Answers that nothing was chosen, unless the choice still arrives. UIKit does not promise whether
  /// the handler of a button runs before or after its dialog is gone.
  func sendNothingSoon() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.send(nil) }
  }

  func fail(_ code: String, _ message: String) {
    send(FlutterError(code: code, message: message, details: nil))
  }
}

/// Also answers when it goes away without a button, like a popover after a tap beside it.
private final class AnsweringAlert: UIAlertController {
  var reply: Reply?

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    reply?.sendNothingSoon()
  }
}

/// An invisible button in the place of one that Flutter drew, which only serves to open a menu.
@available(iOS 17.4, *)
private final class MenuButton: UIButton {
  var onClose: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    showsMenuAsPrimaryAction = true
    isAccessibilityElement = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func contextMenuInteraction(
    _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
    animator: (any UIContextMenuInteractionAnimating)?
  ) {
    super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
    let close = { [weak self] in
      self?.onClose?()
      self?.removeFromSuperview()
    }
    if let animator {
      animator.addCompletion(close)
    } else {
      close()
    }
  }
}
