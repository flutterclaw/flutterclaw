import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

/// What the system's bars show, as values that can be compared and sent.
///
/// Everything has an identifier; the closures behind the buttons stay on this
/// side and are looked up when a tap comes back.
@immutable
final class ChromeSpec {
  const ChromeSpec({
    this.shell,
    this.columns = const [],
    this.bare = false,
    this.shaded = false,
    this.accent = 0,
    this.badge = 0,
    this.onBadge = 0,
  });

  /// Null on pages that cover the navigation of the app.
  final ChromeShell? shell;

  /// The pages next to each other, from the start edge. Empty when nothing on
  /// the screen wants bars, or while a dialog drawn by Flutter is open.
  final List<ChromeColumn> columns;

  /// The page in front wants no bars. Without this, a page without bars is one
  /// with a dialog over it: its content must not move while the bars are gone.
  final bool bare;

  /// A sheet is open beside the sidebar. The sidebar stays where it is, out of
  /// reach and below a [ChromeShade], and all other bars are gone.
  final bool shaded;

  /// Color of what is selected and of the main action, ARGB.
  final int accent;

  /// Colors of a count that waits for the user, ARGB.
  final int badge;
  final int onBadge;

  bool get visible => !shaded && (shell != null || columns.isNotEmpty);

  /// The sidebar is on the screen, in reach or not.
  bool get hasSidebar => switch (shell) {
    final shell? => shell.sidebar && shell.sidebarShown,
    null => false,
  };

  Map<String, Object?> toMap() => {
    'visible': visible,
    if (bare && !visible) 'bare': true,
    if (shaded) 'shaded': true,
    if (visible || shaded) ...{
      'accent': accent,
      'badge': badge,
      'onBadge': onBadge,
      'shell': ?shell?.toMap(),
      'columns': [for (final column in columns) column.toMap()],
    },
  };
}

/// The part of a scrim that lies over the sidebar. Flutter cannot draw it there,
/// because the bars are above everything of ours.
@immutable
final class ChromeShade {
  const ChromeShade({
    required this.left,
    required this.width,
    required this.color,
  });

  /// In the window, of which it has the whole height.
  final double left;
  final double width;
  final Color color;

  Map<String, Object?> toMap() => {
    'left': left,
    'width': width,
    'color': color.toARGB32(),
  };

  @override
  bool operator ==(Object other) =>
      other is ChromeShade &&
      other.left == left &&
      other.width == width &&
      other.color == color;

  @override
  int get hashCode => Object.hash(left, width, color);
}

/// The navigation of the app: tab bar or sidebar.
@immutable
final class ChromeShell {
  const ChromeShell({
    required this.tabs,
    required this.selected,
    this.hidden = false,
    this.sidebar = false,
    this.sidebarShown = true,
    this.header,
    this.footer,
    this.accessory,
  });

  final List<ChromeTab> tabs;
  final String selected;

  /// A page covers the bar.
  final bool hidden;

  /// Whether the window is wide enough for the sidebar. The button that opens and
  /// closes it is there as well then.
  final bool sidebar;

  /// False once the user has closed the sidebar.
  final bool sidebarShown;
  final ChromeItem? header;
  final ChromeItem? footer;
  final ChromeAccessory? accessory;

  Map<String, Object?> toMap() => {
    'tabs': [for (final tab in tabs) tab.toMap()],
    'selected': selected,
    'hidden': hidden,
    'sidebar': sidebar,
    'sidebarShown': sidebarShown,
    'header': ?header?.toMap(),
    'footer': ?footer?.toMap(),
    'accessory': ?accessory?.toMap(),
  };
}

@immutable
final class ChromeTab {
  const ChromeTab({
    required this.id,
    required this.title,
    required this.symbol,
    this.badge = 0,
    this.badgeLabel,
    this.search = false,
  });

  final String id;
  final String title;

  /// Name of an SF Symbol. UIKit fills the selected one by itself.
  final String symbol;
  final int badge;
  final String? badgeLabel;

  /// Detached at the end of the bar.
  final bool search;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'symbol': symbol,
    'badge': badge,
    'badgeLabel': ?badgeLabel,
    'search': search,
  };
}

/// The strip above the tab bar.
@immutable
final class ChromeAccessory {
  const ChromeAccessory({
    required this.title,
    this.subtitle,
    this.symbol,
    this.action,
  });

  final String title;
  final String? subtitle;
  final String? symbol;
  final ChromeItem? action;

  Map<String, Object?> toMap() => {
    'title': title,
    'subtitle': ?subtitle,
    'symbol': ?symbol,
    'action': ?action?.toMap(),
  };
}

/// The bar of one page.
@immutable
final class ChromeColumn {
  const ChromeColumn({
    required this.page,
    required this.title,
    this.start,
    this.width,
    this.subtitle,
    this.titleVisible = true,
    this.art,
    this.artMoves = false,
    this.titleTappable = false,
    this.titleMenu = const [],
    this.back,
    this.leading,
    this.items = const [],
    this.scrolledUnder = false,
  });

  /// Identifies the page, so that a late tap never reaches another one.
  final int page;

  /// Distance from the start edge of the window and width. Null for the whole
  /// window, which UIKit then lays out without our help.
  final double? start;
  final double? width;

  final String title;
  final String? subtitle;

  /// False while the title is shown large in the content.
  final bool titleVisible;

  /// Key of a picture sent before with [NativeChrome.sendArt].
  final String? art;

  /// Lets [art] breathe. The system animates it without waking us up.
  final bool artMoves;
  final bool titleTappable;
  final List<ChromeMenuEntry> titleMenu;

  /// The label of the back button, or null when there is nothing to go back to.
  final String? back;
  final ChromeItem? leading;
  final List<ChromeItem> items;

  /// Content is below the bar, which turns on the system's edge effect.
  final bool scrolledUnder;

  Map<String, Object?> toMap() => {
    'page': page,
    'start': ?start,
    'width': ?width,
    'title': title,
    'subtitle': ?subtitle,
    'titleVisible': titleVisible,
    'art': ?art,
    'artMoves': artMoves,
    'titleTappable': titleTappable,
    'titleMenu': [for (final entry in titleMenu) entry.toMap()],
    'back': ?back,
    'leading': ?leading?.toMap(),
    'items': [for (final item in items) item.toMap()],
    'scrolledUnder': scrolledUnder,
  };
}

/// A button of a bar.
@immutable
final class ChromeItem {
  const ChromeItem({
    required this.id,
    required this.title,
    this.symbol,
    this.prominent = false,
    this.enabled = true,
    this.selected = false,
    this.tappable = true,
    this.badge = 0,
    this.group = 0,
    this.menu = const [],
  });

  final String id;

  /// Also the label for VoiceOver, the large content viewer and the overflow
  /// menu, so it is never missing.
  final String title;

  /// Null shows [title].
  final String? symbol;
  final bool prominent;
  final bool enabled;
  final bool selected;

  /// Whether a tap does something else than opening [menu].
  final bool tappable;
  final int badge;
  final int group;
  final List<ChromeMenuEntry> menu;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'symbol': ?symbol,
    'prominent': prominent,
    'enabled': enabled,
    'selected': selected,
    'tappable': tappable,
    'badge': badge,
    'group': group,
    'menu': [for (final entry in menu) entry.toMap()],
  };
}

/// An entry of a menu in a bar. It is identified by its place in the tree.
@immutable
final class ChromeMenuEntry {
  const ChromeMenuEntry({
    required this.title,
    this.symbol,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
    this.selected = false,
    this.section = 0,
    this.children = const [],
  });

  final String title;
  final String? symbol;
  final String? subtitle;
  final bool destructive;
  final bool enabled;
  final bool selected;
  final int section;
  final List<ChromeMenuEntry> children;

  Map<String, Object?> toMap() => {
    'title': title,
    'symbol': ?symbol,
    'subtitle': ?subtitle,
    'destructive': destructive,
    'enabled': enabled,
    'selected': selected,
    'section': section,
    'children': [for (final entry in children) entry.toMap()],
  };
}

/// Whether two messages for the channel say the same.
bool samePayload(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map<Object?, Object?> && b is Map<Object?, Object?>) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      if (!b.containsKey(key) || !samePayload(value, b[key])) return false;
    }
    return true;
  }
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!samePayload(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
