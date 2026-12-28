import UIKit

/// The bars of the app on iOS 26 and later: a real `UITabBarController` above the Flutter view, whose
/// pages contain nothing but navigation bars.
///
/// UIKit therefore owns the glass, the badges, the sidebar, what does not fit, Dynamic Type, VoiceOver,
/// the setting for the glass and the bars at the side of an iPhone Duo. Dart owns the state: a tap is
/// shown at once and reported, and the next update from Dart decides.
@available(iOS 26.0, *)
@MainActor
final class ChromeHost: NSObject {
  private struct Tab {
    var spec: ChromeTab
    var tab: UITab
    var page: ChromePageController
  }

  /// Of the orbs in the titles, by the key that Dart has given them.
  var pictures: [String: UIImage] = [:]

  private weak var container: FcChromeController?
  private let overlay = ChromeOverlayView()
  private let controller = UITabBarController()
  private let events: ChromeEvents
  private var tabs: [Tab] = []
  private var spec = ChromeSpec(Payload(nil))
  private var look = ChromeLook()
  private var accessory: ChromeAccessoryView?
  private var header: ChromeItem?
  private var footer: ChromeItem?
  /// The tab that the sidebar shows in the accent, once it has been told.
  private var tinted: String?

  /// UIKit reports our own changes like those of the user.
  private var isApplying = false
  private var insetsAreScheduled = false

  init(container: FcChromeController, events: ChromeEvents) {
    self.container = container
    self.events = events
    super.init()
    overlay.frame = container.view.bounds
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    overlay.isHidden = true
    container.view.addSubview(overlay)

    controller.view.backgroundColor = .clear
    controller.view.isOpaque = false
    // Minimizing follows the finger in a UIScrollView. Our content is not in one.
    controller.tabBarMinimizeBehavior = .never
    controller.sidebar.preferredLayout = .tile
    controller.sidebar.isHidden = true
    controller.delegate = self
    controller.sidebar.delegate = self
    container.embed(controller, in: overlay)
    overlay.bars = controller
    // A tab bar controller needs something to show before the app has said what.
    applying { rebuildTabs([]) }
    setBarsHidden(animated: false)
  }

  func remove() {
    controller.willMove(toParent: nil)
    overlay.removeFromSuperview()
    controller.removeFromParent()
    container?.flutter.additionalSafeAreaInsets = .zero
  }

  // MARK: - Updates

  func update(_ next: ChromeSpec) {
    let previous = spec
    spec = next
    guard next.visible else {
      setBarsHidden(animated: previous.visible && canAnimate)
      // Below a dialog the content stays where it is, although the bars are gone.
      if next.bare { setInsets(.zero) }
      return
    }
    let animated = previous.visible && canAnimate
    overlay.isHidden = false
    var look = ChromeLook(accent: next.accent, badge: next.badge, onBadge: next.onBadge)
    look.changed = !look.hasSameColors(as: self.look)
    self.look = look
    applying {
      if look.changed { applyColors() }
      if let shell = next.shell { apply(shell, animated: animated) }
      selected?.page.update(next.columns, look: look, animated: animated) { pictures[$0] }
      setBarsHidden(animated: animated)
    }
    // The frame that Flutter draws next should know about them already.
    container?.view.layoutIfNeeded()
    tintSidebar()
    publishInsets()
  }

  /// UIKit asks about the look of a row when the user chooses it. It does not when we have selected
  /// the tab, or changed the accent.
  private func tintSidebar() {
    let shown = controller.sidebar.isHidden ? nil : selected?.spec.id
    defer { tinted = shown }
    guard shown != nil, shown != tinted || look.changed else { return }
    for tab in tabs { controller.sidebar.reconfigureItem(for: tab.tab) }
  }

  private var canAnimate: Bool {
    overlay.window != nil && !UIAccessibility.isReduceMotionEnabled
  }

  private var selected: Tab? {
    tabs.first { $0.tab === controller.selectedTab } ?? tabs.first
  }

  private func applying(_ changes: () -> Void) {
    let before = isApplying
    isApplying = true
    changes()
    isApplying = before
  }

  private func applyColors() {
    controller.view.tintColor = look.accent
    controller.tabBar.tintColor = look.accent
    let appearance = UITabBarAppearance(barAppearance: controller.tabBar.standardAppearance)
    // Only the badges: a background of ours would take the place of the glass.
    for item in [
      appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
      appearance.compactInlineLayoutAppearance,
    ] {
      for state in [item.normal, item.selected] {
        state.badgeBackgroundColor = look.badge
        state.badgeTextAttributes = look.onBadge.map { [.foregroundColor: $0] } ?? [:]
      }
    }
    controller.tabBar.standardAppearance = appearance
  }

  private func apply(_ shell: ChromeShell, animated: Bool) {
    if tabs.map(\.spec.id) != shell.tabs.map(\.id)
      || tabs.map(\.spec.search) != shell.tabs.map(\.search)
    {
      rebuildTabs(shell.tabs)
    }
    for (index, next) in shell.tabs.enumerated() where tabs[index].spec != next {
      let tab = tabs[index].tab
      if tab.title != next.title { tab.title = next.title }
      if tabs[index].spec.symbol != next.symbol { tab.image = UIImage(systemName: next.symbol) }
      tab.badgeValue = Self.badge(next)
      tabs[index].spec = next
    }
    if let tab = tabs.first(where: { $0.spec.id == shell.selected })?.tab,
      controller.selectedTab !== tab
    {
      controller.selectedTab = tab
    }
    let mode: UITabBarController.Mode = shell.sidebar ? .tabSidebar : .tabBar
    if controller.mode != mode { controller.mode = mode }
    if header != shell.header || look.changed {
      header = shell.header
      controller.sidebar.headerContentConfiguration = shell.header.map { row($0, in: .header) }
    }
    if footer != shell.footer || look.changed {
      footer = shell.footer
      controller.sidebar.bottomBarView = shell.footer.map {
        row($0, in: .footer).makeContentView()
      }
    }
  }

  private static func badge(_ tab: ChromeTab) -> String? {
    tab.badge > 0 ? tab.badge.formatted() : nil
  }

  private func row(_ item: ChromeItem, in place: ChromeSidebarRow.Place) -> ChromeSidebarRow {
    ChromeSidebarRow(item: item, place: place, accent: look.accent) { [weak self] path in
      self?.events.send("shellItem", ["id": item.id, "path": path])
    }
  }

  private func apply(_ next: ChromeAccessory?, animated: Bool) {
    guard let next else {
      if accessory != nil { controller.setBottomAccessory(nil, animated: animated) }
      accessory = nil
      return
    }
    if let accessory { return accessory.update(next, accent: look.accent) }
    let view = ChromeAccessoryView()
    view.onTap = { [weak self] in self?.events.send("accessory") }
    view.onAction = { [weak self] id, path in
      self?.events.send("shellItem", ["id": id, "path": path])
    }
    view.update(next, accent: look.accent)
    accessory = view
    controller.setBottomAccessory(UITabAccessory(contentView: view), animated: animated)
  }

  /// Everything else about a tab changes in place.
  private func rebuildTabs(_ specs: [ChromeTab]) {
    guard let container else { return }
    let old = tabs
    // Without tabs there is one page, whose bar at the bottom is hidden.
    let empty = ChromeTab(Payload(nil))
    tabs = (specs.isEmpty ? [empty] : specs).map { spec in
      let page =
        old.first { $0.spec.id == spec.id }?.page
        ?? ChromePageController(events: events, window: container.view)
      page.onSafeAreaChange = { [weak self] in self?.scheduleInsets() }
      let tab: UITab
      if spec.search {
        let search = UISearchTab { _ in page }
        // Dart shows a page with a field. UIKit would show its own.
        search.automaticallyActivatesSearch = false
        tab = search
      } else {
        tab = UITab(
          title: spec.title, image: UIImage(systemName: spec.symbol), identifier: spec.id
        ) { _ in page }
      }
      if !spec.title.isEmpty { tab.title = spec.title }
      tab.badgeValue = Self.badge(spec)
      tab.preferredPlacement = .fixed
      return Tab(spec: spec, tab: tab, page: page)
    }
    controller.setTabs(tabs.map(\.tab), animated: false)
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) {
        // Only a prominent tab stands apart from the others, as it did on iOS 26.
        controller.prominentTabIdentifier = tabs.first { $0.spec.search }?.tab.identifier
      }
    #endif
  }

  /// Bars go away by moving out. Fading them would break the glass.
  private func setBarsHidden(animated: Bool) {
    applying {
      let shell = spec.visible ? spec.shell : nil
      let hidesTabs = shell?.hidden ?? true
      // It would stay behind without the tab bar.
      apply(hidesTabs ? nil : shell?.accessory, animated: animated)
      if controller.isTabBarHidden != hidesTabs {
        controller.setTabBarHidden(hidesTabs, animated: animated)
      }
      let hidesSidebar = !(shell?.sidebar ?? false) || !(shell?.sidebarShown ?? false)
      if controller.sidebar.isHidden != hidesSidebar {
        if animated {
          UIView.animate(withDuration: 0.3) { self.controller.sidebar.isHidden = hidesSidebar }
        } else {
          controller.sidebar.isHidden = hidesSidebar
        }
      }
      for tab in tabs {
        tab.page.setBarsHidden(!spec.visible, animated: animated && tab.page === selected?.page)
      }
    }
  }

  // MARK: - Insets

  func windowDidResize() {
    // What was right for a window with bars says nothing about another one below a dialog.
    if spec.visible { scheduleInsets() } else { setInsets(.zero) }
  }

  private func scheduleInsets() {
    guard !insetsAreScheduled else { return }
    insetsAreScheduled = true
    // Once for all bars that move together, because Flutter lays out for each change.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      insetsAreScheduled = false
      publishInsets()
    }
  }

  /// Hands what the bars cover to the Flutter view as safe area, which arrives in Dart as
  /// `MediaQuery.padding` without a message of ours.
  private func publishInsets() {
    guard spec.visible, let container, let page = selected?.page, page.isViewLoaded else { return }
    let window = container.view.bounds
    var free = page.view.convert(page.view.safeAreaLayoutGuide.layoutFrame, to: container.view)
    // The sidebar does not count as safe area everywhere.
    let unobscured = controller.view.convert(
      controller.contentLayoutGuide.layoutFrame, to: container.view)
    if !unobscured.isEmpty { free = free.intersection(unobscured) }
    guard !free.isNull, !free.isEmpty else { return }
    let top = page.columns.map { $0.contentTop(in: container.view) }.max() ?? free.minY
    let outer = container.view.safeAreaInsets
    setInsets(
      UIEdgeInsets(
        top: max(0, max(top, free.minY) - outer.top),
        left: max(0, free.minX - outer.left),
        bottom: max(0, window.maxY - free.maxY - outer.bottom),
        right: max(0, window.maxX - free.maxX - outer.right)))
  }

  private func setInsets(_ insets: UIEdgeInsets) {
    guard let flutter = container?.flutter, flutter.additionalSafeAreaInsets != insets else {
      return
    }
    flutter.additionalSafeAreaInsets = insets
  }
}

// MARK: - What the user does

@available(iOS 26.0, *)
extension ChromeHost: UITabBarControllerDelegate, UITabBarController.Sidebar.Delegate {
  func tabBarController(
    _ tabBarController: UITabBarController, shouldSelectTab tab: UITab
  ) -> Bool {
    // Only the user gets here. A tap on the selected tab is not reported otherwise.
    if tab === tabBarController.selectedTab { report(tab) }
    return true
  }

  func tabBarController(
    _ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?
  ) {
    guard !isApplying, selectedTab !== previousTab else { return }
    report(selectedTab)
  }

  func tabBarController(
    _ tabBarController: UITabBarController,
    sidebarVisibilityWillChange sidebar: UITabBarController.Sidebar,
    animator: any UITabBarController.Sidebar.Animating
  ) {
    guard !isApplying else { return }
    // The property has its new value only after this call.
    DispatchQueue.main.async { [weak self] in
      guard let self, let shell = spec.shell, shell.sidebar else { return }
      let shown = !controller.sidebar.isHidden
      guard shown != shell.sidebarShown else { return }
      events.send("sidebar", ["shown": shown])
      scheduleInsets()
    }
  }

  /// The selected tab has the accent, also the one the app starts with: UIKit leaves that one gray.
  func tabBarController(
    _ tabBarController: UITabBarController, sidebar: UITabBarController.Sidebar,
    update item: UITabSidebarItem
  ) {
    var content = item.defaultContentConfiguration()
    if item.configurationState.isSelected, let accent = look.accent {
      content.textProperties.color = accent
      content.imageProperties.tintColor = accent
    }
    item.contentConfiguration = content
  }

  private func report(_ tab: UITab) {
    guard let id = tabs.first(where: { $0.tab === tab })?.spec.id else { return }
    events.send("tab", ["id": id])
  }
}
