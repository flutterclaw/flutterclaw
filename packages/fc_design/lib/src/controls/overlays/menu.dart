import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import 'menu_region.dart';
import 'menu_route.dart';
import 'notice_center.dart';
import 'overlay.dart';

/// Opens a menu that grows out of the control that opened it.
class FcMenu extends StatelessWidget {
  const FcMenu({required this.actions, required this.builder, super.key});

  final List<FcAction> actions;

  /// Builds the control, which calls `open`.
  final Widget Function(BuildContext context, VoidCallback open) builder;

  @override
  Widget build(BuildContext context) =>
      builder(context, () => _open(context, actions));

  static Future<void> _open(
    BuildContext context,
    List<FcAction> actions,
  ) async {
    if (actions.isEmpty) return;
    if (context.fc.isApple && FcNativeDialogs.hasMenus) {
      final notices = NoticeCenter.of(context)..menus.value += 1;
      final path = await FcNativeDialogs.menu(
        items: _native(actions),
        anchor: FcNativeDialogs.anchorOf(context),
      ).whenComplete(() => notices.menus.value -= 1);
      if (path == null || path.isEmpty) return;
      var chosen = actions[path.first];
      for (final index in path.skip(1)) {
        chosen = chosen.children[index];
      }
      chosen.onSelected?.call();
      return;
    }
    final navigator = Navigator.of(context, rootNavigator: true);
    final chosen = await navigator.push(
      MenuRoute(
        actions: actions,
        anchor: rectIn(navigator, context),
        motion: context.fc.motion,
        isApple: context.fc.isApple,
        surroundings: Surroundings.of(context, navigator),
      ),
    );
    chosen?.onSelected?.call();
  }

  static List<FcNativeMenuItem> _native(List<FcAction> actions) => [
    for (final action in actions)
      FcNativeMenuItem(
        action.label,
        symbol: action.icon?.sfSymbol,
        subtitle: action.subtitle,
        destructive: action.destructive,
        selected: action.selected,
        enabled: action.enabled,
        section: action.section,
        children: _native(action.children),
      ),
  ];
}

/// Opens a menu about [child] on a long press and on a right click. On iOS the
/// child lifts off the page.
class FcContextMenu extends StatelessWidget {
  const FcContextMenu({
    required this.actions,
    required this.child,
    this.radius,
    super.key,
  });

  /// Empty turns the long press off.
  final List<FcAction> actions;

  /// Corners of the lifted [child] on iOS. Defaults to those of a card.
  final double? radius;

  final Widget child;

  @override
  Widget build(BuildContext context) => MenuRegion(
    actions: actions,
    radius: radius,
    builder: (context, open) =>
        Semantics(onLongPress: actions.isEmpty ? null : open, child: child),
  );
}
