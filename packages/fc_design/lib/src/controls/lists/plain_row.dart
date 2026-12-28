import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../action.dart';
import '../feedback/indicators.dart';
import '../overlays/menu_region.dart';
import '../tappable.dart';
import 'plain_surface.dart';
import 'row_layout.dart';
import 'row_scope.dart';
import 'row_tile.dart';

/// A row without a group around it, for long lists such as the chats. Full width,
/// one line for the title and up to two for the subtitle, and more of both when the
/// user has large text.
class FcPlainRow extends StatelessWidget {
  const FcPlainRow({
    required this.title,
    this.subtitle,
    this.subtitleTone,
    this.subtitleIcon,
    this.leading,
    this.meta,
    this.badge = 0,
    this.badgeLabel,
    this.unread = false,
    this.pinned = false,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.last = false,
    this.enabled = true,
    this.menu = const [],
    this.maxTitleLines = 1,
    this.maxSubtitleLines = 2,
    this.semanticLabel,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// Colors the subtitle and puts the symbol of the tone in front of it.
  final FcTone? subtitleTone;

  /// In place of the symbol of the tone.
  final FcIcon? subtitleIcon;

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

  /// Nothing of its kind follows, so that no line does either.
  final bool last;

  final bool enabled;

  /// Opens on a long press and on a right click.
  final List<FcAction> menu;

  /// More than one where the end of the title matters: in many languages the verb
  /// stands there, so a request is not understood without it.
  final int maxTitleLines;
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
    final last = this.last || (RowScope.of(context)?.last ?? false);
    final dot = fc.isApple && _hasDot ? leading : null;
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
      child: PlainSurface(
        selected: selected,
        onTap: onTap,
        builder: (context, {required quiet}) => RowLayout(
          metrics: !fc.isApple
              ? _material
              : hasLargeText(context)
              ? _iosLarge
              : _ios,
          separator: !fc.isApple || quiet || last
              ? BorderSide.none
              : hairline(context),
          leading: dot == null ? leading : _withDot(context, dot),
          title: semanticLabel == null
              ? content
              : ExcludeSemantics(child: content),
        ),
      ),
    );
  }

  bool get _hasDot => unread && badge == 0 && trailing == null;

  /// Where Mail and Messages have it: in the margin, before everything else.
  Widget _withDot(BuildContext context, Widget leading) => Stack(
    clipBehavior: Clip.none,
    children: [
      PositionedDirectional(
        start: -(_ios.start + _dot) / 2,
        top: 0,
        bottom: 0,
        child: Center(child: _dotOf(context)),
      ),
      leading,
    ],
  );

  Widget _dotOf(BuildContext context) => Semantics(
    label: badgeLabel,
    child: SizedBox.square(
      dimension: _dot,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? context.colors.onAccentContainer
              : context.colors.accent,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );

  static const double _dot = 10;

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

  static final _iosLarge = _ios.large;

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
    final large = hasLargeText(context);

    final titleLines = linesFor(context, maxTitleLines);
    final title = CutLine.of(
      NaturalText.label(
        this.title,
        maxLines: titleLines,
        style: (fc.isApple || unread ? fc.type.headline : fc.type.body)
            .copyWith(color: ink),
      ),
      lines: titleLines,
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
                WholeWords(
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
      _ when _hasDot && !(fc.isApple && leading != null) => _dotOf(context),
      _ => null,
    };
    final subtitleLines = linesFor(context, maxSubtitleLines);
    final subtitle = this.subtitle == null
        ? null
        : CutLine.of(
            ToneText(
              this.subtitle!,
              tone: enabled ? subtitleTone : null,
              icon: subtitleIcon,
              maxLines: subtitleLines,
              style: fc.type.callout.copyWith(color: quiet),
            ),
            lines: subtitleLines,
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
