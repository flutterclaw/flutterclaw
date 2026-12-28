import UIKit

/// A button above or below the tabs of the sidebar, which looks like one of them.
struct ChromeSidebarRow: UIContentConfiguration {
  /// UIKit gives the two places different edges, and neither is that of the tabs.
  enum Place {
    case header, footer

    /// From the edge of the row to the middle of the symbols of the tabs, and to their titles.
    var symbolCenter: CGFloat { self == .header ? 30 : 46 }
    var titleStart: CGFloat { symbolCenter + 24 }
    /// Above and below. The header has the rhythm of the tabs, which follow it.
    var margin: CGFloat { self == .header ? 0 : 4 }
  }

  var item: ChromeItem
  var place: Place
  var accent: UIColor?
  /// The way to an entry of the menu, or nothing for the button itself.
  var onTap: @MainActor ([Int]) -> Void

  @MainActor func makeContentView() -> any UIView & UIContentView { ChromeSidebarRowView(self) }
  func updated(for state: any UIConfigurationState) -> ChromeSidebarRow { self }
}

@MainActor
private final class ChromeSidebarRowView: UIView, UIContentView {
  private static let edge: CGFloat = 8
  /// Like the symbols of the tabs. What we measure has to be what the button draws.
  private static let symbolStyle = UIImage.SymbolConfiguration(textStyle: .body, scale: .large)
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
      button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.edge),
      button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.edge),
      button.topAnchor.constraint(equalTo: topAnchor, constant: row.place.margin),
      button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -row.place.margin),
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    apply()
    if #available(iOS 17.0, *) {
      // A cell is asked again when the size of the text changes. The bar at the bottom is not one.
      registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
        (view: ChromeSidebarRowView, _) in view.apply()
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  private func apply() {
    guard let row = configuration as? ChromeSidebarRow else { return }
    let item = row.item
    var look = UIButton.Configuration.plain()
    look.title = item.title
    look.titleLineBreakMode = .byTruncatingTail
    let symbol = item.symbol.flatMap {
      UIImage(systemName: $0, withConfiguration: Self.symbolStyle)
    }
    // Symbols differ in width. Those of the tabs stand in the middle of a column of their own.
    let half = (symbol?.size.width ?? 0) / 2
    let place = row.place
    look.image = symbol
    look.preferredSymbolConfigurationForImage = Self.symbolStyle
    look.imagePadding = symbol == nil ? 0 : max(6, place.titleStart - place.symbolCenter - half)
    look.imageColorTransformer = UIConfigurationColorTransformer { _ in row.accent ?? .tintColor }
    look.baseForegroundColor = .label
    let start = symbol == nil ? place.titleStart : place.symbolCenter - half
    look.contentInsets = .init(
      top: 8, leading: max(0, start - Self.edge), bottom: 8, trailing: 12)
    button.configuration = look
    button.isEnabled = item.enabled
    button.isSelected = item.selected
    button.accessibilityIdentifier = "sidebar.\(item.id)"
    button.menu = item.menu.isEmpty ? nil : item.menu.menu(pick: row.onTap)
    button.showsMenuAsPrimaryAction = !item.tappable && !item.menu.isEmpty
  }
}
