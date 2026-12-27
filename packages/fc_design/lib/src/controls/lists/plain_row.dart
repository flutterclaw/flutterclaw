import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show InkWell, Material;

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import '../feedback/indicators.dart';
import '../overlays/menu_region.dart';
import '../pressable.dart';
import '../tappable.dart';
import 'row_layout.dart';
import 'row_scope.dart';
import 'row_tile.dart';

/// A row without a group around it, for long lists such as the chats. Full width,
/// one line for the title and up to two for the subtitle.
class FcPlainRow extends StatelessWidget {
  const FcPlainRow({
    required this.title,
    this.subtitle,
    this.subtitleTone,
    this.leading,
    this.meta,
    this.badge = 0,
    this.badgeLabel,
    this.unread = false,
    this.pinned = false,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    this.menu = const [],
    this.maxSubtitleLines = 2,
    this.semanticLabel,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// Colors the subtitle and puts the symbol of the tone in front of it.
  final FcTone? subtitleTone;

  final Widget? leading;

  /// A time, at the end of the first line.
  final String? meta;

  /// How many things wait. 0 shows none.
  final int badge;

  /// The badge in words, for screen readers.
  final String? badgeLabel;

  /// Emphasizes the title and shows a dot if there is no [badge].
  final bool unread;

  /// Shows a pin next to [meta].
  final bool pinned;

  /// At the end of the second line, in place of the badge.
  final Widget? trailing;

  final VoidCallback? onTap;

  /// The row whose page is shown next to the list.
  final bool selected;

  final bool enabled;

  /// Opens on a long press and on a right click.
  final List<FcAction> menu;

  final int maxSubtitleLines;

  /// In place of the texts, for screen readers.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final swipe = RowScope.of(context)?.swipe ?? const <FcAction>[];
    final menu = this.menu.isEmpty ? swipe : this.menu;
    if (menu.isEmpty || !enabled) return _row(context, null, swipe);
    return MenuRegion(
      actions: menu,
      radius: context.fc.shape.card,
      builder: (context, open) => _row(context, open, swipe),
    );
  }

  Widget _row(
    BuildContext context,
    VoidCallback? openMenu,
    List<FcAction> swipe,
  ) {
    final fc = context.fc;
    final onTap = enabled ? this.onTap : null;
    final last = RowScope.of(context)?.last ?? false;
    final content = _content(context);
    return Semantics(
      container: true,
      button: this.onTap != null ? true : null,
      enabled: this.onTap != null ? enabled : null,
      selected: selected ? true : null,
      label: semanticLabel,
      onTap: onTap,
      onLongPress: openMenu,
      customSemanticsActions: swipe.isEmpty || !enabled
          ? null
          : {
              for (final action in swipe)
                CustomSemanticsAction(label: action.label): ?action.onSelected,
            },
      child: _PlainSurface(
        selected: selected,
        onTap: onTap,
        builder: (context, {required quiet}) => RowLayout(
          metrics: fc.isApple ? _ios : _material,
          separator: !fc.isApple || quiet || last
              ? BorderSide.none
              : hairline(context),
          leading: leading,
          title: semanticLabel == null
              ? content
              : ExcludeSemantics(child: content),
        ),
      ),
    );
  }

  static const _ios = RowMetrics(
    start: 16,
    end: 16,
    vertical: 10,
    minHeight: 64,
    gap: 12,
    leadingWidth: 40,
    lineGap: 0,
    topAlignFrom: double.infinity,
  );

  static const _material = RowMetrics(
    start: 16,
    end: 16,
    vertical: 10,
    minHeight: 72,
    gap: 16,
    leadingWidth: 40,
    lineGap: 0,
    topAlignFrom: double.infinity,
  );

  Widget _content(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final selectedInk = colors.onAccentContainer;
    final ink = !enabled
        ? colors.textTertiary
        : selected
        ? selectedInk
        : colors.text;
    final quiet = !enabled
        ? colors.textTertiary
        : selected
        ? selectedInk.withValues(alpha: 0.8)
        : colors.textSecondary;
    // From here on a time next to the name would leave no room for the name.
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;

    final title = Text(
      this.title,
      maxLines: large ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: (fc.isApple || unread ? fc.type.headline : fc.type.body).copyWith(
        color: ink,
      ),
    );
    final meta = this.meta == null && !pinned
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (pinned)
                FcIconView(
                  FcIcon.pin,
                  size: MediaQuery.textScalerOf(context).scale(14),
                  color: quiet,
                ),
              if (this.meta case final text?)
                Text(
                  text,
                  maxLines: 1,
                  style: (fc.isApple ? fc.type.callout : fc.type.footnote)
                      .copyWith(
                        color: quiet,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
            ],
          );
    final mark = switch (null) {
      _ when trailing != null => trailing,
      _ when badge > 0 => FcBadge(count: badge, label: badgeLabel),
      _ when unread => Semantics(
        label: badgeLabel,
        child: SizedBox.square(
          dimension: 10,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? ink : colors.accent,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
      _ => null,
    };
    final subtitle = this.subtitle == null
        ? null
        : ToneText(
            this.subtitle!,
            tone: enabled ? subtitleTone : null,
            maxLines: maxSubtitleLines,
            style: fc.type.callout.copyWith(color: quiet),
          );

    if (large) {
      return Row(
        spacing: FcSpace.x2,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [title, ?subtitle, ?meta],
            ),
          ),
          ?mark,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: FcSpace.x2,
          children: [
            Expanded(child: title),
            ?meta,
          ],
        ),
        if (subtitle != null || mark != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FcSpace.x3,
            children: [
              Expanded(child: subtitle ?? const SizedBox.shrink()),
              if (mark != null)
                // In the middle of the first line of the subtitle.
                SizedBox(
                  height: MediaQuery.textScalerOf(
                    context,
                  ).scale(fc.type.callout.fontSize! * fc.type.callout.height!),
                  child: Center(widthFactor: 1, child: mark),
                ),
            ],
          ),
      ],
    );
  }
}

/// Full width at rest; what is selected becomes a shape of its own.
class _PlainSurface extends StatelessWidget {
  const _PlainSurface({
    required this.selected,
    required this.onTap,
    required this.builder,
  });

  final bool selected;
  final VoidCallback? onTap;

  /// Builds the row. It is `quiet` when no line should follow it.
  final Widget Function(BuildContext context, {required bool quiet}) builder;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final detached = RowScope.of(context)?.detached ?? false;
    if (!fc.isApple) {
      final shape = fc.shape.rounded(fc.shape.card);
      return Material(
        color: selected
            ? fc.colors.accentContainer
            : detached
            ? fc.colors.page
            : fc.colors.page.withValues(alpha: 0),
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          excludeFromSemantics: true,
          child: builder(context, quiet: true),
        ),
      );
    }
    return Pressable(
      onTap: onTap,
      builder: (context, state) {
        final lit = state.pressed || state.hovered;
        final color = selected
            ? fc.colors.accentContainer
            : lit
            ? fc.colors.pressed.withValues(
                alpha: fc.colors.pressed.a * (state.pressed ? 1 : 0.5),
              )
            : detached
            ? fc.colors.page
            : null;
        return FocusRing(
          visible: state.focused,
          radius: 0,
          child: AnimatedContainer(
            duration: lit ? Duration.zero : fc.motion.duration(FcMove.fade),
            decoration: selected
                ? ShapeDecoration(
                    color: color,
                    shape: _Inset(fc.shape.rounded(fc.shape.card), FcSpace.x2),
                  )
                : ShapeDecoration(
                    color: color ?? fc.colors.page.withValues(alpha: 0),
                    shape: const RoundedRectangleBorder(),
                  ),
            child: builder(context, quiet: selected || state.pressed),
          ),
        );
      },
    );
  }
}

/// [shape], smaller at the sides.
class _Inset extends ShapeBorder {
  const _Inset(this.shape, this.inset);

  final ShapeBorder shape;
  final double inset;

  Rect _inner(Rect rect) => Rect.fromLTRB(
    rect.left + inset,
    rect.top,
    rect.right - inset,
    rect.bottom,
  );

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getInnerPath(_inner(rect), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getOuterPath(_inner(rect), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _Inset(shape.scale(t), inset * t);
}
