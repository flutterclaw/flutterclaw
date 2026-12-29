import UIKit

/// An entry of a menu. It has no name of its own: Dart finds it by its place in the tree.
struct ChromeMenuEntry: Equatable {
  var title: String
  var symbol: String?
  var subtitle: String?
  var destructive: Bool
  var enabled: Bool
  var selected: Bool
  var section: Int
  var children: [ChromeMenuEntry]

  init(_ map: Payload) {
    title = map.string("title") ?? ""
    symbol = map.string("symbol")
    subtitle = map.string("subtitle")
    destructive = map.bool("destructive")
    enabled = map.bool("enabled", or: true)
    selected = map.bool("selected")
    section = map.int("section")
    children = map.children("children").map(ChromeMenuEntry.init)
  }
}

extension Array where Element == ChromeMenuEntry {
  /// `pick` gets one index for each level of the menu.
  @MainActor
  func menu(title: String = "", pick: @escaping @MainActor ([Int]) -> Void) -> UIMenu {
    UIMenu(title: title, children: elements(below: [], pick))
  }

  @MainActor
  fileprivate func elements(
    below path: [Int], _ pick: @escaping @MainActor ([Int]) -> Void
  ) -> [UIMenuElement] {
    var sections: [(number: Int, elements: [UIMenuElement])] = []
    for (index, entry) in enumerated() {
      let element = entry.element(at: path + [index], pick)
      if sections.last?.number == entry.section {
        sections[sections.count - 1].elements.append(element)
      } else {
        sections.append((entry.section, [element]))
      }
    }
    if sections.count < 2 { return sections.first?.elements ?? [] }
    return sections.map { UIMenu(options: .displayInline, children: $0.elements) }
  }
}

extension ChromeMenuEntry {
  @MainActor
  fileprivate func element(
    at path: [Int], _ pick: @escaping @MainActor ([Int]) -> Void
  ) -> UIMenuElement {
    let image = symbol.flatMap { UIImage(systemName: $0) }
    if !children.isEmpty {
      let menu = UIMenu(title: title, image: image, children: children.elements(below: path, pick))
      if #available(iOS 16.0, *) { menu.subtitle = subtitle }
      return menu
    }
    var attributes: UIMenuElement.Attributes = []
    if destructive { attributes.insert(.destructive) }
    if !enabled { attributes.insert(.disabled) }
    let action = UIAction(
      title: title, image: image, attributes: attributes, state: selected ? .on : .off
    ) { _ in pick(path) }
    if #available(iOS 16.0, *) { action.subtitle = subtitle }
    return action
  }
}
