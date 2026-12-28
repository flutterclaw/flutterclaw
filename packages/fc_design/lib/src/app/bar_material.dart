import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../controls/feedback/indicators.dart';
import '../controls/focus_mark.dart';
import '../controls/overlays/menu.dart';
import '../foundation/direction.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/text_width.dart';
import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import 'bar_apple.dart' show TitleTap;
import 'bar_item.dart';
import 'bar_material_title.dart';
import 'bar_title_text.dart';
import 'layout.dart';
import 'page.dart';
import 'pane_material.dart';
import 'strings.dart';

/// Of the small bar, and of the large one when content has scrolled below it.
const double barHeight = 64;

/// The small app bar of Material 3 Expressive.
class MaterialBar extends StatelessWidget {
  const MaterialBar(this.parts, {super.key});

  final PageParts parts;

  @override
  Widget build(BuildContext context) => Material(
    color: parts.scrolledUnder ? _scrolledColor(context, parts) : parts.color,
    animationDuration: Durations.short4,
    child: SafeArea(
      bottom: false,
      child: SizedBox(
        height: barHeight,
        child: _BarRow(parts, title: _SmallTitle(parts)),
      ),
    ),
  );
}

/// A page made of groups already has the color that others get when content is
/// below the bar, so the bar takes the next one.
///
/// In a pane that is the color of the ground around it, and the pane would look
/// cut off. A pane that has the color of the ground itself has no edges to see:
/// its bar stays as it is, or it would be a box in the middle of nothing.
Color _scrolledColor(BuildContext context, PageParts parts) {
  final scheme = Theme.of(context).colorScheme;
  final grouped = parts.page.grouped;
  if (MaterialPane.holds(context)) {
    return parts.color == MaterialPane.groundOf(context)
        ? parts.color
        : scheme.surfaceContainerLow;
  }
  return grouped ? scheme.surfaceContainerHigh : scheme.surfaceContainer;
}

/// Back or menu, title, actions.
class _BarRow extends StatelessWidget {
  const _BarRow(this.parts, {this.title});

  final PageParts parts;
  final Widget? title;

  @override
  Widget build(BuildContext context) {
    final leading = parts.leading;
    final back = parts.back;
    final items = parts.page.items;
    // A symbol has air of its own around it. A title and a filled button have
    // none: they begin and end where the rows below them do.
    final isFilled =
        items.isNotEmpty && items.last.prominent && items.last.showLabel;
    final toRows = parts.marginOf(context) - FcSpace.x1;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: FcSpace.x1,
        end: isFilled ? toRows : FcSpace.x1,
      ),
      child: FocusMark(
        child: Row(
          children: [
            if (leading != null)
              MaterialBarButton(leading)
            else if (back != null)
              IconButton(
                onPressed: back,
                tooltip: context.strings.back,
                icon: const FcIconView(FcIcon.back),
              ),
            Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: leading == null && back == null ? toRows : FcSpace.x1,
                  end: FcSpace.x2,
                ),
                child: title,
              ),
            ),
            for (final item in items) MaterialBarButton(item),
          ],
        ),
      ),
    );
  }
}

class _SmallTitle extends StatelessWidget {
  const _SmallTitle(this.parts);

  final PageParts parts;

  @override
  Widget build(BuildContext context) {
    final page = parts.page;
    final type = context.type;
    final colors = context.colors;
    // Android marks what drops down. A title that leads to a page has no symbol.
    final hasMenu = page.onTitleTap == null && page.titleMenu.isNotEmpty;
    // Two lines have to fit into the fixed height of the bar, those of Hindi and Korean too,
    // which are taller than ours.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: page.subtitle == null ? 1.4 : 1.3,
      child: TitleTap(
        page: page,
        builder: (context, onTap) => Semantics(
          header: true,
          button: onTap != null,
          child: FocusMark(
            // The ink is as high as the bar, and the page begins below it.
            placesOf: (box) => [
              Rect.fromCenter(
                center: box.size.center(Offset.zero),
                width: box.size.width,
                height: math.min(box.size.height, 48),
              ),
            ],
            child: InkWell(
              onTap: onTap,
              customBorder: context.fc.shape.rounded(FcSpace.x3),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    if (page.titleLeading case final leading?) ...[
                      leading,
                      const SizedBox(width: FcSpace.x3),
                    ],
                    Flexible(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (page.titleLeading == null &&
                              page.subtitle == null)
                            BarTitleText(
                              page.title,
                              style: Theme.of(context).textTheme.titleLarge!,
                              lower: type.headline.copyWith(
                                color: colors.text,
                                height: 1.2,
                              ),
                            )
                          else
                            NaturalText.label(
                              page.title,
                              maxLines: 1,
                              style: page.titleLeading == null
                                  ? Theme.of(context).textTheme.titleLarge
                                  : type.headline.copyWith(color: colors.text),
                            ),
                          if (page.subtitle case final subtitle?)
                            NaturalText.label(
                              subtitle,
                              maxLines: 1,
                              style: type.caption.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (hasMenu)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: FcSpace.x1,
                        ),
                        child: FcIconView(
                          FcIcon.down,
                          size: 20,
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The large flexible app bar: the title is big and moves into the bar when the
/// content scrolls.
class FlexibleBar extends StatelessWidget {
  const FlexibleBar(this.parts, {required this.top, super.key});

  final PageParts parts;

  /// Height of the status bar, which it covers.
  final double top;

  /// Height of the bar that stays, below the status bar.
  static const double collapsed = barHeight;

  @override
  Widget build(BuildContext context) {
    final page = parts.page;
    final theme = Theme.of(context);
    final inRow = RowTitle.fitting(context, parts);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final base = page.subtitle == null ? 120.0 : 144.0;
    // The heights of Material assume text of normal size.
    final grow = (base - barHeight) * (scaler.scale(16) / 16 - 1);
    final lines = inRow == null ? _linesOf(context, scaler) : 1;
    final title = context.type.largeTitle;
    final more = (lines - 1) * scaler.scale(title.fontSize!) * title.height!;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _FlexibleDelegate(
        parts: parts,
        top: top,
        height: inRow?.height ?? base + math.max(0, grow) + more,
        inRow: inRow,
        large: _LargeTitle(parts, scaler: scaler, lines: lines),
        row: _BarRow(parts),
        small: _SmallTitle(parts),
        scrolled: _scrolledColor(context, parts),
        theme: theme,
        margin: parts.marginOf(context),
      ),
    );
  }

  /// Two for a title that is wider than the page. With a word that is wider than
  /// the page it stays in one and becomes smaller, because half a word would be
  /// harder to read.
  int _linesOf(BuildContext context, TextScaler scaler) {
    final page = parts.page;
    double widthOf(String text) =>
        widthOfText(context, text, context.type.largeTitle, textScaler: scaler);
    // A pane beside others tells its own width; without panes the window does.
    final isPane = FcPaneScope.maybeOf(context)?.split ?? false;
    final room =
        MediaQuery.sizeOf(context).width -
        (isPane ? 0 : FcLayout.of(context).navigation.width) -
        2 * parts.marginOf(context) -
        // An orb and the space after it.
        (page.titleLeading == null ? 0 : FcSpace.x12 + FcSpace.x3) -
        (page.subtitle == null &&
                (page.onTitleTap != null || page.titleMenu.isNotEmpty)
            ? FcSpace.x8
            : 0);
    if (widthOf(page.title) <= room) return 1;
    return page.title.split(' ').any((word) => widthOf(word) > room) ? 1 : 2;
  }
}

class _LargeTitle extends StatelessWidget {
  const _LargeTitle(this.parts, {required this.scaler, required this.lines});

  final PageParts parts;
  final TextScaler scaler;

  /// Of the title.
  final int lines;

  @override
  Widget build(BuildContext context) {
    final page = parts.page;
    final fc = context.fc;
    final subtitle = page.subtitle;
    final opens = page.onTitleTap != null || page.titleMenu.isNotEmpty;
    Widget arrow(double size) =>
        FcIconView(FcIcon.down, size: size, color: fc.colors.textSecondary);
    final title = NaturalText.label(
      page.title,
      maxLines: lines,
      style: fc.type.largeTitle.copyWith(color: fc.colors.text),
    );
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scaler),
      child: TitleTap(
        page: page,
        builder: (context, onTap) => Semantics(
          header: true,
          button: onTap != null,
          child: FocusMark(
            child: InkWell(
              onTap: onTap,
              customBorder: fc.shape.rounded(FcSpace.x3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (page.titleLeading case final leading?) ...[
                    leading,
                    const SizedBox(width: FcSpace.x3),
                  ],
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // The name of a place is never cut off.
                            Flexible(
                              child: lines > 1
                                  ? title
                                  : FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: title,
                                    ),
                            ),
                            if (opens && subtitle == null) arrow(28),
                          ],
                        ),
                        if (subtitle != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: NaturalText.label(
                                  subtitle,
                                  maxLines: 1,
                                  style: fc.type.callout.copyWith(
                                    color: fc.colors.textSecondary,
                                  ),
                                ),
                              ),
                              if (opens) arrow(18),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FlexibleDelegate extends SliverPersistentHeaderDelegate {
  _FlexibleDelegate({
    required this.parts,
    required this.top,
    required this.height,
    required this.inRow,
    required this.large,
    required this.row,
    required this.small,
    required this.scrolled,
    required this.theme,
    required this.margin,
  });

  final PageParts parts;
  final double top;
  final double height;

  /// Set if the title stands beside the buttons. Then neither [large] nor [small]
  /// is shown.
  final RowTitle? inRow;
  final Widget large;
  final Widget row;
  final Widget small;
  final Color scrolled;
  final ThemeData theme;
  final double margin;

  /// The small title only shows at the very end.
  static const _late = Cubic(0.8, 0, 0.8, 0.15);

  @override
  double get maxExtent => top + height;

  @override
  double get minExtent => top + barHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final done = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    return Material(
      color: done >= 1 || overlaps ? scrolled : parts.color,
      animationDuration: Durations.short4,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (inRow case final title?)
                PositionedDirectional(
                  start: margin,
                  end: title.buttons,
                  top: 0,
                  child: RowTitleView(title, page: parts.page, done: done),
                )
              else if (done < 1)
                Positioned(
                  left: margin,
                  right: margin,
                  bottom: FcSpace.x3 - FcSpace.x2 * done,
                  child: ExcludeSemantics(
                    excluding: done >= 0.5,
                    child: Opacity(opacity: 1 - done, child: large),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: barHeight,
                child: inRow != null
                    ? row
                    : _FlexibleRow(
                        parts: parts,
                        opacity: _late.transform(done),
                        title: small,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_FlexibleDelegate oldDelegate) =>
      parts != oldDelegate.parts ||
      top != oldDelegate.top ||
      height != oldDelegate.height ||
      inRow != oldDelegate.inRow ||
      scrolled != oldDelegate.scrolled ||
      theme != oldDelegate.theme ||
      margin != oldDelegate.margin;
}

class _FlexibleRow extends StatelessWidget {
  const _FlexibleRow({
    required this.parts,
    required this.opacity,
    required this.title,
  });

  final PageParts parts;
  final double opacity;
  final Widget title;

  @override
  Widget build(BuildContext context) => _BarRow(
    parts,
    title: opacity <= 0
        ? null
        : IgnorePointer(
            ignoring: opacity < 0.5,
            child: ExcludeSemantics(
              excluding: opacity < 0.5,
              child: Opacity(opacity: opacity, child: title),
            ),
          ),
  );
}

/// An icon button of an app bar, or a word.
class MaterialBarButton extends StatelessWidget {
  const MaterialBarButton(this.item, {super.key});

  final FcBarItem item;

  @override
  Widget build(BuildContext context) {
    Widget button(VoidCallback? onTap, [VoidCallback? onLongPress]) {
      if (item.showLabel) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x1),
          child: item.prominent
              ? FilledButton(onPressed: onTap, child: WholeWords(item.label))
              : TextButton(onPressed: onTap, child: WholeWords(item.label)),
        );
      }
      final icon = Stack(
        clipBehavior: Clip.none,
        children: [
          FcIconView(item.icon, fill: item.selected ? 1 : 0),
          if (item.badge > 0)
            PositionedDirectional(
              start: 13,
              top: -6,
              child: MediaQuery.withNoTextScaling(
                child: FcBadge(count: item.badge),
              ),
            ),
        ],
      );
      return item.prominent
          ? IconButton.filled(
              onPressed: onTap,
              onLongPress: onLongPress,
              tooltip: item.label,
              icon: icon,
            )
          : IconButton(
              onPressed: onTap,
              onLongPress: onLongPress,
              tooltip: item.label,
              isSelected: item.selected ? true : null,
              icon: icon,
            );
    }

    return item.menu.isEmpty
        ? button(item.onPressed)
        : FcMenu(
            actions: item.menu,
            builder: (context, open) => button(
              item.onPressed ?? open,
              item.onPressed == null ? null : open,
            ),
          );
  }
}
