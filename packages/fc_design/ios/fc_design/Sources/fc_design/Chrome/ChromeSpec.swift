import UIKit

/// What the bars show. Mirrors `chrome_spec.dart`.
struct ChromeSpec: Equatable {
  var visible: Bool
  /// The page on the screen has no bars, so nothing may be reserved for them.
  var bare: Bool
  /// A sheet of Flutter is open beside the sidebar, the one bar that stays then: it is dimmed with the
  /// page, and nothing reaches it.
  var shaded: Bool
  var accent: UIColor?
  var badge: UIColor?
  var onBadge: UIColor?
  var shell: ChromeShell?
  var columns: [ChromeColumn]

  /// Of the bar at the bottom or at the top, and of the sidebar with it.
  var hidesTabs: Bool { shell?.hidden ?? true }
  var hidesSidebar: Bool {
    guard let shell else { return true }
    return !shell.sidebar || !shell.sidebarShown
  }
  /// The strip above the tabs. It would stay behind without them, and stand over a sheet.
  var strip: ChromeAccessory? { hidesTabs || shaded ? nil : shell?.accessory }

  init(_ map: Payload) {
    visible = map.bool("visible")
    bare = map.bool("bare")
    shaded = map.bool("shaded")
    accent = map.color("accent")
    badge = map.color("badge")
    onBadge = map.color("onBadge")
    shell = map.child("shell").map(ChromeShell.init)
    columns = map.children("columns").map(ChromeColumn.init)
  }
}

/// The part of the scrim of a sheet that lies over the sidebar, as it is in this frame.
struct ChromeShade: Equatable {
  /// In the window, of which it has the whole height.
  var left: CGFloat
  var width: CGFloat
  var color: UIColor

  /// Nil when nothing is dimmed.
  init?(_ map: Payload) {
    guard let left = map.number("left"), let width = map.number("width"),
      let color = map.color("color")
    else { return nil }
    self.left = left
    self.width = width
    self.color = color
  }
}

/// The navigation of the app.
struct ChromeShell: Equatable {
  var tabs: [ChromeTab]
  var selected: String
  var hidden: Bool
  /// The window is wide enough for a sidebar, which the user may still have closed.
  var sidebar: Bool
  var sidebarShown: Bool
  var header: ChromeItem?
  var footer: ChromeItem?
  var accessory: ChromeAccessory?

  init(_ map: Payload) {
    tabs = map.children("tabs").map(ChromeTab.init)
    selected = map.string("selected") ?? ""
    hidden = map.bool("hidden")
    sidebar = map.bool("sidebar")
    sidebarShown = map.bool("sidebarShown")
    header = map.child("header").map(ChromeItem.init)
    footer = map.child("footer").map(ChromeItem.init)
    accessory = map.child("accessory").map(ChromeAccessory.init)
  }
}

struct ChromeTab: Equatable {
  var id: String
  var title: String
  var symbol: String
  var badge: Int
  var search: Bool

  init(_ map: Payload) {
    id = map.string("id") ?? ""
    title = map.string("title") ?? ""
    symbol = map.string("symbol") ?? ""
    badge = map.int("badge")
    search = map.bool("search")
  }
}

/// The strip above the tab bar.
struct ChromeAccessory: Equatable {
  var title: String
  var subtitle: String?
  var symbol: String?
  var action: ChromeItem?

  init(_ map: Payload) {
    title = map.string("title") ?? ""
    subtitle = map.string("subtitle")
    symbol = map.string("symbol")
    action = map.child("action").map(ChromeItem.init)
  }
}

/// The bar of one page.
struct ChromeColumn: Equatable {
  var page: Int
  /// Distance from the start edge of the window, and width. Nil fills the window.
  var start: CGFloat?
  var width: CGFloat?
  var title: ChromeTitle
  var back: String?
  var leading: ChromeItem?
  var items: [ChromeItem]
  var scrolledUnder: Bool

  init(_ map: Payload) {
    page = map.int("page")
    start = map.number("start")
    width = map.number("width")
    title = ChromeTitle(map)
    back = map.string("back")
    leading = map.child("leading").map(ChromeItem.init)
    items = map.children("items").map(ChromeItem.init)
    scrolledUnder = map.bool("scrolledUnder")
  }
}

struct ChromeTitle: Equatable {
  var title: String
  var subtitle: String?
  /// False while the title stands large in the content.
  var visible: Bool
  /// Key of a picture that Dart sent before.
  var art: String?
  var artMoves: Bool
  var tappable: Bool
  var menu: [ChromeMenuEntry]

  /// Whether a tap on it does something.
  var opens: Bool { tappable || !menu.isEmpty }

  init(_ map: Payload) {
    title = map.string("title") ?? ""
    subtitle = map.string("subtitle")
    visible = map.bool("titleVisible", or: true)
    art = map.string("art")
    artMoves = map.bool("artMoves")
    tappable = map.bool("titleTappable")
    menu = map.children("titleMenu").map(ChromeMenuEntry.init)
  }
}

/// A button of a bar.
struct ChromeItem: Equatable {
  var id: String
  var title: String
  /// Nil shows the title.
  var symbol: String?
  var prominent: Bool
  var enabled: Bool
  var selected: Bool
  /// Whether a tap does something else than opening the menu.
  var tappable: Bool
  var badge: Int
  var group: Int
  var menu: [ChromeMenuEntry]

  init(id: String, title: String, symbol: String?) {
    self.id = id
    self.title = title
    self.symbol = symbol
    prominent = false
    enabled = true
    selected = false
    tappable = true
    badge = 0
    // On its own piece of glass.
    group = -1
    menu = []
  }

  init(_ map: Payload) {
    id = map.string("id") ?? ""
    title = map.string("title") ?? ""
    symbol = map.string("symbol")
    prominent = map.bool("prominent")
    enabled = map.bool("enabled", or: true)
    selected = map.bool("selected")
    tappable = map.bool("tappable", or: true)
    badge = map.int("badge")
    group = map.int("group")
    menu = map.children("menu").map(ChromeMenuEntry.init)
  }
}
