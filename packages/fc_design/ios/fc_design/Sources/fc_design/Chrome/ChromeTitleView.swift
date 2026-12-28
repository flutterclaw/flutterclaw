import UIKit

/// The title of a bar: a name, a line below it, the picture of an agent before it.
///
/// A button in every case, because it can turn into one. With a picture it stands on its own piece of
/// glass, like the name of a person in Messages.
@available(iOS 26.0, *)
@MainActor
final class ChromeTitleView: UIButton {
  private var spec: ChromeTitle?
  private var picture: UIImage?
  private var breathes = false

  /// Behind a title with a picture that opens a menu. A button has room for one image only, and that
  /// is the picture.
  private let arrow = UIImageView(image: UIImage(systemName: "chevron.down"))
  private static let arrowEdge: CGFloat = 14
  private static let arrowGap: CGFloat = 6

  /// The entry of the menu that was chosen, or nothing for a tap on the title itself.
  var onTap: (([Int]) -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    // The bar asks a view of its own layout for the smallest size, which cuts a title to one letter.
    translatesAutoresizingMaskIntoConstraints = false
    // Two lines have to fit into the fixed height of a bar. Who needs larger text presses longer.
    maximumContentSizeCategory = .extraLarge
    showsLargeContentViewer = true
    addInteraction(UILargeContentViewerInteraction())
    addAction(UIAction { [weak self] _ in self?.onTap?([]) }, for: .primaryActionTriggered)
    accessibilityIdentifier = "bar.title"
    arrow.preferredSymbolConfiguration = .init(textStyle: .caption2, scale: .small)
    arrow.tintColor = .secondaryLabel
    arrow.contentMode = .center
    arrow.isHidden = true
    addSubview(arrow)
    registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
      (view: ChromeTitleView, _) in
      guard let spec = view.spec else { return }
      view.configuration = view.makeConfiguration(spec, view.picture)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(resumeBreathing),
      name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  func update(_ next: ChromeTitle, picture: UIImage?, animated: Bool) {
    let last = spec
    guard next != last || picture !== self.picture else { return }
    spec = next
    self.picture = picture

    arrow.isHidden = picture == nil || next.tappable || next.menu.isEmpty
    configuration = makeConfiguration(next, picture)
    isUserInteractionEnabled = next.opens
    accessibilityTraits = next.opens ? [.header, .button] : .header
    accessibilityLabel = [next.title, next.subtitle].compactMap { $0 }.joined(separator: ", ")
    largeContentTitle = next.title
    showsMenuAsPrimaryAction = !next.tappable && !next.menu.isEmpty
    if next.menu != last?.menu {
      menu =
        next.menu.isEmpty ? nil : next.menu.menu { [weak self] path in self?.onTap?(path) }
    }
    breathes = next.artMoves && picture != nil
    resumeBreathing()
    invalidateIntrinsicContentSize()
    superview?.setNeedsLayout()

    accessibilityElementsHidden = !next.visible
    if picture != nil {
      // Glass must not become transparent bit by bit.
      alpha = 1
      isHidden = !next.visible
    } else {
      isHidden = false
      let show = { self.alpha = next.visible ? 1 : 0 }
      if animated, last != nil, last?.visible != next.visible {
        UIView.animate(withDuration: 0.2, animations: show)
      } else {
        show()
      }
    }
  }

  /// The bar shows its title again whenever it lays itself out, also next to the large one on the page.
  override var alpha: CGFloat {
    didSet {
      if spec?.visible == false, alpha != 0 { super.alpha = 0 }
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard !arrow.isHidden else { return }
    // The button puts in its glass later than the arrow, and only where it is needed.
    if subviews.last !== arrow { bringSubviewToFront(arrow) }
    let size = arrow.intrinsicContentSize
    let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
    arrow.frame = CGRect(
      x: isMirrored ? Self.arrowEdge : bounds.width - Self.arrowEdge - size.width,
      y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
  }

  // MARK: - Size

  override var intrinsicContentSize: CGSize {
    CGSize(width: naturalWidth, height: super.intrinsicContentSize.height)
  }

  override func sizeThatFits(_ size: CGSize) -> CGSize {
    CGSize(width: min(naturalWidth, size.width), height: super.sizeThatFits(size).height)
  }

  /// With everything on it in full. The bar takes away what it has no room for.
  private var naturalWidth: CGFloat {
    guard let look = configuration else { return 0 }
    let text = [look.attributedTitle, look.attributedSubtitle]
      .compactMap { $0.map { NSAttributedString($0).size().width } }.max() ?? 0
    var symbol = look.image
    if picture == nil, let size = look.preferredSymbolConfigurationForImage {
      symbol = symbol?.applyingSymbolConfiguration(size)
    }
    let image = symbol.map { $0.size.width + look.imagePadding } ?? 0
    return (look.contentInsets.leading + image + text + look.contentInsets.trailing).rounded(.up) + 1
  }

  private func makeConfiguration(
    _ spec: ChromeTitle, _ picture: UIImage?
  ) -> UIButton.Configuration {
    var look: UIButton.Configuration = picture != nil && spec.opens ? .glass() : .plain()
    let hasSubtitle = !(spec.subtitle ?? "").isEmpty
    var title = AttributedString(spec.title)
    title.uiKit.font =
      hasSubtitle ? font(.subheadline).withWeight(.semibold) : font(.headline)
    look.attributedTitle = title
    if hasSubtitle, let text = spec.subtitle {
      var subtitle = AttributedString(text)
      subtitle.uiKit.font = font(.caption1)
      subtitle.uiKit.foregroundColor = .secondaryLabel
      look.attributedSubtitle = subtitle
    }
    look.titleLineBreakMode = .byTruncatingTail
    look.subtitleLineBreakMode = .byTruncatingTail
    look.titlePadding = 0
    look.baseForegroundColor = .label
    if let picture {
      look.image = picture.withRenderingMode(.alwaysOriginal)
      look.imagePadding = 8
      look.titleAlignment = .leading
      let end =
        arrow.isHidden
        ? 16 : Self.arrowGap + arrow.intrinsicContentSize.width + Self.arrowEdge
      look.contentInsets = .init(top: 6, leading: 6, bottom: 6, trailing: end)
      look.cornerStyle = .capsule
    } else {
      look.titleAlignment = .center
      look.contentInsets = .init(top: 4, leading: 8, bottom: 4, trailing: 8)
      if spec.opens {
        look.image = UIImage(systemName: "chevron.down")
        look.preferredSymbolConfigurationForImage = .init(textStyle: .caption2, scale: .small)
        look.imagePlacement = .trailing
        look.imagePadding = 4
      }
    }
    return look
  }

  /// In the size that the limit above leaves.
  private func font(_ style: UIFont.TextStyle) -> UIFont {
    .preferredFont(forTextStyle: style, compatibleWith: traitCollection)
  }

  // MARK: - The orb of a working agent

  override func didMoveToWindow() {
    super.didMoveToWindow()
    resumeBreathing()
  }

  /// Core Animation drops what repeats when the view leaves the window or the app the screen.
  @objc private func resumeBreathing() {
    guard let layer = imageView?.layer else { return }
    let key = "breath"
    guard breathes, window != nil, !UIAccessibility.isReduceMotionEnabled else {
      layer.removeAnimation(forKey: key)
      return
    }
    guard layer.animation(forKey: key) == nil else { return }
    let breath = CABasicAnimation(keyPath: "transform.scale")
    breath.fromValue = 0.97
    breath.toValue = 1.03
    breath.duration = 2
    breath.autoreverses = true
    breath.repeatCount = .infinity
    breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    breath.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
    layer.add(breath, forKey: key)
  }
}
