import '../../controls/action.dart';
import '../bar_item.dart';
import 'chrome_spec.dart';

extension FcBarItemPayload on FcBarItem {
  ChromeItem toChrome({bool prominent = false}) => ChromeItem(
    id: id,
    title: label,
    symbol: showLabel ? null : icon.sfSymbol,
    prominent: prominent || this.prominent,
    enabled: enabled,
    selected: selected,
    tappable: onPressed != null,
    badge: badge,
    group: group,
    menu: menu.toChrome(),
  );
}

extension FcActionsPayload on List<FcAction> {
  List<ChromeMenuEntry> toChrome() => [
    for (final action in this)
      ChromeMenuEntry(
        title: action.label,
        symbol: action.icon?.sfSymbol,
        subtitle: action.subtitle,
        destructive: action.destructive,
        enabled: action.enabled,
        selected: action.selected,
        section: action.section,
        children: action.children.toChrome(),
      ),
  ];

  /// Runs the entry at [path]. A menu may have changed while it was open; an
  /// entry that is gone does nothing.
  void runAt(List<int> path) {
    var entries = this;
    FcAction? action;
    for (final index in path) {
      if (index >= entries.length) return;
      action = entries[index];
      entries = action.children;
    }
    action?.onSelected?.call();
  }
}

/// Runs what the system reported for [item]: a tap, or an entry of its menu.
void runBarItem(FcBarItem item, List<int> path) =>
    path.isEmpty ? item.onPressed?.call() : item.menu.runAt(path);
