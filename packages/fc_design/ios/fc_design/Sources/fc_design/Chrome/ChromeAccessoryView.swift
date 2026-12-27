import UIKit

/// The running task in the strip above the tab bar. UIKit draws the glass around it.
@available(iOS 26.0, *)
@MainActor
final class ChromeAccessoryView: UIView {
  private let main = UIButton(configuration: .plain())
  private let end = UIButton(configuration: .plain())
  private var spec: ChromeAccessory?
  private var accent: UIColor?

  var onTap: (() -> Void)?
  /// The button at the end, with the way to the entry of its menu.
  var onAction: ((String, [Int]) -> Void)?

  init() {
    super.init(frame: .zero)
    main.contentHorizontalAlignment = .leading
    main.accessibilityIdentifier = "bar.accessory"
    main.maximumContentSizeCategory = .extraLarge
    main.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .primaryActionTriggered)
    end.setContentHuggingPriority(.required, for: .horizontal)
    end.setContentCompressionResistancePriority(.required, for: .horizontal)
    end.addAction(
      UIAction { [weak self] _ in
        if let id = self?.spec?.action?.id { self?.onAction?(id, []) }
      }, for: .primaryActionTriggered)

    let row = UIStackView(arrangedSubviews: [main, end])
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor),
      row.trailingAnchor.constraint(equalTo: trailingAnchor),
      row.topAnchor.constraint(equalTo: topAnchor),
      row.bottomAnchor.constraint(equalTo: bottomAnchor),
      end.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    registerForTraitChanges([UITraitTabAccessoryEnvironment.self]) {
      (view: ChromeAccessoryView, _) in view.apply()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  func update(_ next: ChromeAccessory, accent: UIColor?) {
    guard next != spec || accent != self.accent else { return }
    spec = next
    self.accent = accent
    apply()
  }

  private func apply() {
    guard let spec else { return }
    // Beside a minimized tab bar there is room for one line.
    let isInline = traitCollection.tabAccessoryEnvironment == .inline
    var look = UIButton.Configuration.plain()
    look.title = spec.title
    look.subtitle = isInline ? nil : spec.subtitle
    look.titleTextAttributesTransformer = .init { text in
      var text = text
      text.uiKit.font = UIFont.preferredFont(forTextStyle: .subheadline)
        .withWeight(.semibold)
      return text
    }
    look.titleLineBreakMode = .byTruncatingTail
    look.subtitleLineBreakMode = .byTruncatingTail
    look.titlePadding = 0
    look.image = spec.symbol.flatMap { UIImage(systemName: $0) }
    look.imagePadding = 12
    let tint = accent
    look.imageColorTransformer = UIConfigurationColorTransformer { _ in tint ?? .tintColor }
    look.baseForegroundColor = .label
    look.contentInsets = .init(top: 4, leading: 16, bottom: 4, trailing: 8)
    main.configuration = look

    end.isHidden = spec.action == nil
    guard let item = spec.action else { return }
    var small = UIButton.Configuration.plain()
    small.image = item.symbol.flatMap { UIImage(systemName: $0) }
    small.title = item.symbol == nil ? item.title : nil
    small.baseForegroundColor = .label
    end.configuration = small
    end.isEnabled = item.enabled
    end.accessibilityLabel = item.title
    end.showsMenuAsPrimaryAction = !item.tappable && !item.menu.isEmpty
    end.menu =
      item.menu.isEmpty
      ? nil : item.menu.menu { [weak self] path in self?.onAction?(item.id, path) }
  }
}

extension UIFont {
  /// The same size with another weight.
  func withWeight(_ weight: UIFont.Weight) -> UIFont {
    .systemFont(ofSize: pointSize, weight: weight)
  }
}
