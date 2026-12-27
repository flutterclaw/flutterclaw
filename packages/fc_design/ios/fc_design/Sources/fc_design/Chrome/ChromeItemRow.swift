import UIKit

/// The buttons at one side of a navigation bar.
///
/// A button is kept while it means the same and only its state changes: replacing it would close its
/// open menu. When a page replaces another, UIKit morphs buttons with the same identifier.
@available(iOS 26.0, *)
@MainActor
final class ChromeItemRow {
  enum Side { case leading, trailing }

  private struct Entry {
    var spec: ChromeItem
    var item: UIBarButtonItem
  }

  private let side: Side
  private weak var navigationItem: UINavigationItem?
  private var page = 0
  private var entries: [Entry] = []

  /// Page, button, and the way to the entry of its menu, which is empty for the button itself.
  var onTap: ((Int, String, [Int]) -> Void)?

  init(_ side: Side, of navigationItem: UINavigationItem) {
    self.side = side
    self.navigationItem = navigationItem
  }

  func update(_ specs: [ChromeItem], page: Int, look: ChromeLook, animated: Bool) {
    let known = page == self.page ? entries : []
    self.page = page
    let next = specs.map { spec in
      if let entry = known.first(where: { $0.spec.isSameButton(as: spec) }) {
        if entry.spec != spec || look.changed { apply(spec, to: entry.item, look) }
        return Entry(spec: spec, item: entry.item)
      }
      return Entry(spec: spec, item: make(spec, look))
    }
    let changed =
      next.count != entries.count
      || !zip(next, entries).allSatisfy { $0.item === $1.item && $0.spec.group == $1.spec.group }
    entries = next
    guard changed else { return }
    switch side {
    case .leading:
      navigationItem?.setLeftBarButtonItems(arranged(next), animated: animated)
    case .trailing:
      // UIKit lays these out from the edge inward.
      navigationItem?.setRightBarButtonItems(arranged(next).reversed(), animated: animated)
    }
  }

  /// Neighbors of one group share a piece of glass. The main action never does.
  private func arranged(_ entries: [Entry]) -> [UIBarButtonItem] {
    var result: [UIBarButtonItem] = []
    var last: ChromeItem?
    for entry in entries {
      if let last, last.group != entry.spec.group || last.prominent || entry.spec.prominent {
        result.append(.fixedSpace())
      }
      result.append(entry.item)
      last = entry.spec
    }
    return result
  }

  private func make(_ spec: ChromeItem, _ look: ChromeLook) -> UIBarButtonItem {
    let page = page
    let image = spec.symbol.flatMap { UIImage(systemName: $0) }
    let item: UIBarButtonItem
    if spec.tappable {
      item = UIBarButtonItem(
        primaryAction: UIAction(title: spec.title, image: image) { [weak self] _ in
          self?.onTap?(page, spec.id, [])
        })
    } else {
      item = UIBarButtonItem(title: spec.title, image: image, target: nil, action: nil, menu: nil)
    }
    item.identifier = spec.id
    item.accessibilityIdentifier = "bar.\(spec.id)"
    if spec.prominent { item.style = .prominent }
    apply(spec, to: item, look)
    return item
  }

  private func apply(_ spec: ChromeItem, to item: UIBarButtonItem, _ look: ChromeLook) {
    let page = page
    item.isEnabled = spec.enabled
    item.isSelected = spec.selected
    // The accent is for the one main action and for what is switched on.
    item.tintColor = spec.prominent || spec.selected ? look.accent : nil
    item.accessibilityLabel = spec.title
    item.accessibilityValue = spec.badge > 0 ? "\(spec.badge)" : nil
    item.menu =
      spec.menu.isEmpty
      ? nil : spec.menu.menu { [weak self] path in self?.onTap?(page, spec.id, path) }
    if spec.badge > 0 {
      var badge = UIBarButtonItem.Badge.count(spec.badge)
      badge.backgroundColor = look.badge
      badge.foregroundColor = look.onBadge
      item.badge = badge
    } else {
      item.badge = nil
    }
  }
}

/// Colors that come from Dart.
@MainActor
struct ChromeLook {
  var accent: UIColor?
  var badge: UIColor?
  var onBadge: UIColor?
  /// They are not those of the last update.
  var changed = true

  func hasSameColors(as other: ChromeLook) -> Bool {
    accent == other.accent && badge == other.badge && onBadge == other.onBadge
  }
}

extension ChromeItem {
  /// Whether one button can show both, without being made anew.
  fileprivate func isSameButton(as other: ChromeItem) -> Bool {
    id == other.id && title == other.title && symbol == other.symbol
      && prominent == other.prominent && tappable == other.tappable
      && menu.isEmpty == other.menu.isEmpty
  }
}
