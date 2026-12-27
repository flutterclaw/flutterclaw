import UIKit

/// A button above or below the tabs of the sidebar, which looks like one of them.
struct ChromeSidebarRow: UIContentConfiguration {
  var item: ChromeItem
  var accent: UIColor?
  /// The way to an entry of the menu, or nothing for the button itself.
  var onTap: @MainActor ([Int]) -> Void

  @MainActor func makeContentView() -> any UIView & UIContentView { ChromeSidebarRowView(self) }
  func updated(for state: any UIConfigurationState) -> ChromeSidebarRow { self }
}

@MainActor
private final class ChromeSidebarRowView: UIView, UIContentView {
  private let button = UIButton(configuration: .plain())

  var configuration: any UIContentConfiguration {
    didSet { apply() }
  }

  init(_ row: ChromeSidebarRow) {
    configuration = row
    super.init(frame: .zero)
    button.contentHorizontalAlignment = .leading
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addAction(
      UIAction { [weak self] _ in (self?.configuration as? ChromeSidebarRow)?.onTap([]) },
      for: .primaryActionTriggered)
    addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      button.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    apply()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  private func apply() {
    guard let row = configuration as? ChromeSidebarRow else { return }
    let item = row.item
    var look = UIButton.Configuration.plain()
    look.title = item.title
    look.titleLineBreakMode = .byTruncatingTail
    look.image = item.symbol.flatMap { UIImage(systemName: $0) }
    look.imagePadding = 12
    look.imageColorTransformer = UIConfigurationColorTransformer { _ in row.accent ?? .tintColor }
    look.baseForegroundColor = .label
    look.contentInsets = .init(top: 8, leading: 12, bottom: 8, trailing: 12)
    button.configuration = look
    button.isEnabled = item.enabled
    button.isSelected = item.selected
    button.accessibilityIdentifier = "sidebar.\(item.id)"
    button.menu = item.menu.isEmpty ? nil : item.menu.menu(pick: row.onTap)
    button.showsMenuAsPrimaryAction = !item.tappable && !item.menu.isEmpty
  }
}
