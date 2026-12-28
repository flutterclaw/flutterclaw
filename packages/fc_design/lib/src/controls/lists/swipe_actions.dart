import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import '../one_line.dart';

/// The buttons in the space that the row has left.
class SwipeActions extends StatelessWidget {
  const SwipeActions({
    required this.offset,
    required this.armed,
    required this.actions,
    required this.buttonWidth,
    required this.gap,
    required this.onTap,
    required this.top,
    super.key,
  });

  static const double _padding = 6;

  final double offset;
  final double armed;
  final List<FcAction> actions;

  /// Of each while the row stands open.
  final double buttonWidth;
  final double gap;
  final ValueChanged<FcAction> onTap;
  final double top;

  /// Enough for the longest of their words. Large ones become smaller.
  static double widthOf(BuildContext context, List<FcAction> actions) => [
    74.0,
    for (final action in actions)
      math.min(
        2 * _padding +
            widthOfText(
              context,
              _wordOf(action),
              _style(context),
              textScaler: TextScaler.noScaling,
            ),
        120.0,
      ),
  ].reduce(math.max).ceilToDouble();

  static String _wordOf(FcAction action) => action.short ?? action.label;

  static TextStyle _style(BuildContext context) => context.fc.type.caption
      .copyWith(fontWeight: FontWeight.w600, letterSpacing: 0);

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final leading = offset > 0;
    final space = offset.abs();
    final count = actions.length;
    // All of them share the space until the first one takes it over.
    final share = math.max<double>(0, space / count - gap);
    final all = math.max<double>(0, space - gap);
    final first = share + (all - share) * armed.clamp(0.0, 1.0);
    final others = count == 1
        ? 0.0
        : math.max<double>(0, (space - first - gap) / (count - 1) - gap);
    final buttons = [
      for (final (index, action) in actions.indexed)
        SizedBox(
          width: index == 0 ? first : others,
          child: _ActionButton(
            action: action,
            index: index,
            width: buttonWidth,
            leading: leading,
            onTap: () => onTap(action),
          ),
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Align(
        alignment: leading
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        child: SizedBox(
          width: space,
          child: OverflowBox(
            alignment: leading
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            maxWidth: double.infinity,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The first one is at the edge, on both sides.
                for (final button in leading ? buttons : buttons.reversed) ...[
                  if (!leading) SizedBox(width: gap),
                  button,
                  if (leading) SizedBox(width: gap),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.action,
    required this.index,
    required this.width,
    required this.leading,
    required this.onTap,
  });

  final FcAction action;
  final int index;

  /// While the row stands open.
  final double width;
  final bool leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final (fill, ink) = _colors(context);
    final onTap = action.enabled ? this.onTap : null;
    return Semantics(
      container: true,
      button: true,
      enabled: action.enabled,
      label: action.label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (width < 1) return const SizedBox.shrink();
            final height = constraints.maxHeight;
            final radius = math.min(
              fc.isApple ? fc.shape.group : fc.shape.card,
              math.min(width, height) / 2,
            );
            // Appears once there is room for it.
            final shown = ((width - 24) / 36).clamp(0.0, 1.0);
            final icon = action.icon;
            final tall =
                icon != null &&
                height >= MediaQuery.textScalerOf(context).scale(34) + 22;
            return DecoratedBox(
              decoration: ShapeDecoration(
                color: fill,
                shape: fc.shape.rounded(radius),
              ),
              child: Opacity(
                opacity: shown,
                child: OverflowBox(
                  maxWidth: math.max(width, this.width),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 2,
                    children: [
                      if (icon != null)
                        FcIconView(icon, size: 22, color: ink, fill: 1),
                      if (icon == null || tall)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: SwipeActions._padding,
                          ),
                          child: FcOneLine(
                            SwipeActions._wordOf(action),
                            style: SwipeActions._style(context)
                                .copyWith(color: ink),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  (Color, Color) _colors(BuildContext context) {
    final colors = context.colors;
    final tone = action.destructive ? FcTone.danger : action.tone;
    if (tone != null && tone != FcTone.neutral) {
      final set = colors.tone(tone);
      return (set.solid, set.onSolid);
    }
    if (tone == null && index == 0) return (colors.accent, colors.onAccent);
    return (colors.outline, colors.page);
  }
}
