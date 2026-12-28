import 'package:material_ui/material_ui.dart';

import '../controls/action.dart';
import '../controls/focus_mark.dart';
import '../controls/overlays/notice.dart';
import '../foundation/icons.dart';
import '../foundation/large_text.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/whole_words.dart';
import '../material/motion.dart';
import '../material/states.dart';
import 'bar_item.dart';
import 'strings.dart';

/// The one main action of a page on Android: a floating button that says what it
/// does until the content scrolls, or opens its choices above itself.
class PageFab extends StatelessWidget {
  const PageFab(this.action, {required this.extended, super.key});

  final FcBarItem action;

  /// Whether the label is shown next to the icon.
  final bool extended;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(FcSpace.x4),
    // A notice would lie over the button, and over its choices.
    child: FcNoticeInset(
      // One for all, or the choices would cover the marks of each other.
      child: FocusMark(
        child: action.onPressed == null && action.menu.length >= 2
            ? _FabMenu(action)
            : _ExtendedFab(action, extended: extended),
      ),
    ),
  );
}

/// Says which action floats above the content of a page. Null if there is none.
class FabScope extends InheritedWidget {
  const FabScope({required this.label, required super.child, super.key});

  final String? label;

  static String? labelOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FabScope>()?.label;

  @override
  bool updateShouldNotify(FabScope oldWidget) => label != oldWidget.label;
}

class _ExtendedFab extends StatelessWidget {
  const _ExtendedFab(this.action, {required this.extended});

  final FcBarItem action;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StatesBuilder<bool>(
      select: (states) => states.contains(WidgetState.pressed),
      builder: (context, states, pressed) => SpringBuilder(
        value: pressed ? 24 : 16,
        visibleDelta: 0.2,
        builder: (context, radius, child) => Material(
          color: scheme.primaryContainer,
          elevation: 3,
          shadowColor: scheme.shadow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        child: Tooltip(
          message: extended ? '' : action.label,
          child: Semantics(
            button: true,
            enabled: action.onPressed != null,
            label: action.label,
            excludeSemantics: true,
            onTap: action.onPressed,
            child: InkWell(
              statesController: states,
              onTap: action.onPressed,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56, minWidth: 56),
                child: SpringBuilder(
                  value: extended ? 1 : 0,
                  move: FcMove.regular,
                  builder: (context, open, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FcIconView(
                          action.icon,
                          size: 24,
                          color: scheme.onPrimaryContainer,
                        ),
                        if (open > 0.01)
                          Flexible(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              widthFactor: open.clamp(0, 1.2),
                              heightFactor: 1,
                              child: Opacity(
                                opacity: open.clamp(0, 1),
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: FcSpace.x2,
                                  ),
                                  child: WholeWords(
                                    action.label,
                                    maxLines: linesFor(context, 1),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          color: scheme.onPrimaryContainer,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button that opens two to six related actions above itself. Closed entries
/// are not in the tree, so neither a screen reader nor the keyboard finds them.
class _FabMenu extends StatefulWidget {
  const _FabMenu(this.action);

  final FcBarItem action;

  @override
  State<_FabMenu> createState() => _FabMenuState();
}

class _FabMenuState extends State<_FabMenu> {
  bool _open = false;

  void _set(bool open) {
    if (open != _open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.action.menu;
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _set(false);
      },
      child: TapRegion(
        onTapOutside: _open ? (_) => _set(false) : null,
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // One slow spring counts the visible entries, from below.
              SpringBuilder(
                value: _open ? entries.length.toDouble() : 0,
                move: FcMove.fade,
                visibleDelta: 0.5,
                builder: (context, count, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (index, entry) in entries.indexed)
                      _FabMenuEntry(
                        entry,
                        visible: index >= entries.length - count.round(),
                        interactive: _open,
                        onTap: () {
                          _set(false);
                          entry.onSelected?.call();
                        },
                      ),
                    SizedBox(
                      height:
                          FcSpace.x2 * (count / entries.length).clamp(0.0, 1.0),
                    ),
                  ],
                ),
              ),
              _ToggleFab(
                open: _open,
                icon: widget.action.icon,
                label: _open ? context.strings.close : widget.action.label,
                onPressed: () => _set(!_open),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FabMenuEntry extends StatelessWidget {
  const _FabMenuEntry(
    this.entry, {
    required this.visible,
    required this.interactive,
    required this.onTap,
  });

  final FcAction entry;
  final bool visible;
  final bool interactive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SpringBuilder(
      value: visible ? 1 : 0,
      move: FcMove.fade,
      builder: (context, alpha, child) => alpha <= 0.01 && !visible
          ? const SizedBox.shrink()
          : IgnorePointer(
              ignoring: !interactive,
              child: ExcludeSemantics(
                excluding: !interactive,
                child: Opacity(opacity: alpha.clamp(0, 1), child: child),
              ),
            ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: FcSpace.x1),
        child: Material(
          color: scheme.primaryContainer,
          shape: const StadiumBorder(),
          elevation: 3,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: entry.enabled ? onTap : null,
            child: Semantics(
              button: true,
              child: SpringBuilder(
                from: 0,
                value: visible ? 1 : 0,
                builder: (context, width, child) => Align(
                  widthFactor: width < 0 ? 0 : width,
                  heightFactor: 1,
                  alignment: AlignmentDirectional.centerEnd,
                  child: child,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 56,
                    minHeight: 56,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: FcSpace.x6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: FcSpace.x2,
                      children: [
                        if (entry.icon case final icon?)
                          FcIconView(
                            icon,
                            size: 24,
                            color: scheme.onPrimaryContainer,
                          ),
                        Flexible(
                          child: WholeWords(
                            entry.label,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: scheme.onPrimaryContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Turns from a rounded square into a circle while its menu is open.
class _ToggleFab extends StatelessWidget {
  const _ToggleFab({
    required this.open,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final bool open;
  final FcIcon icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SpringBuilder(
      value: open ? 1 : 0,
      builder: (context, t, _) {
        final color = t.clamp(0.0, 1.0);
        return FloatingActionButton(
          heroTag: null,
          tooltip: label,
          onPressed: onPressed,
          backgroundColor: Color.lerp(
            scheme.primaryContainer,
            scheme.primary,
            color,
          ),
          foregroundColor: Color.lerp(
            scheme.onPrimaryContainer,
            scheme.onPrimary,
            color,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular((16 + 12 * t).clamp(0, 28)),
          ),
          child: Semantics(
            expanded: open,
            child: FcIconView(
              color > 0.5 ? FcIcon.close : icon,
              size: 24 - 4 * color,
            ),
          ),
        );
      },
    );
  }
}
