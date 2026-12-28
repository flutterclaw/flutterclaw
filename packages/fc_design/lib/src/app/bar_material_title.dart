import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../controls/focus_mark.dart';

import '../foundation/direction.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/text_width.dart';
import '../foundation/theme.dart';
import 'bar_apple.dart' show TitleTap;
import 'bar_material.dart' show barHeight;
import 'layout.dart';
import 'page.dart';

/// Measures of a large title that stands in the row of the buttons and becomes
/// the title of the small bar by shrinking where it is. The first page of a
/// destination has nothing before its title, so a row of its own for the title
/// would leave the one above it nearly empty.
@immutable
final class RowTitle {
  const RowTitle._({
    required this.title,
    required this.subtitle,
    required this.opens,
    required this.big,
    required this.small,
    required this.bigSub,
    required this.smallSub,
    required this.width,
    required this.buttons,
    required this.scaler,
  });

  /// Null if the title has no room beside the buttons, or something before it.
  static RowTitle? fitting(BuildContext context, PageParts parts) {
    final page = parts.page;
    if (parts.leading != null ||
        parts.back != null ||
        page.titleLeading != null ||
        page.items.any((item) => item.showLabel)) {
      return null;
    }
    final type = context.type;
    final text = MediaQuery.textScalerOf(context);
    final scaler = text.clamp(maxScaleFactor: 1.6);
    // What the small bar allows, which has a fixed height.
    final least = text.clamp(maxScaleFactor: 1.4);
    double line(TextStyle style, TextScaler scaler) =>
        scaler.scale(style.fontSize!) * style.height!;
    double widthOf(String text, TextStyle style) =>
        widthOfText(context, text, style, textScaler: scaler).ceilToDouble();

    final opens = page.onTitleTap != null || page.titleMenu.isNotEmpty;
    final subtitle = page.subtitle;
    final arrow = opens && subtitle == null ? FcSpace.x8 : 0;
    final title = widthOf(page.title, type.largeTitle) + arrow;
    final buttons = FcSpace.x1 + 48.0 * page.items.length;
    // A pane beside others tells its own width; without panes the window does,
    // which includes the rail.
    final rail = FcPaneScope.maybeOf(context)?.split ?? false
        ? 0.0
        : FcLayout.of(context).navigation.width;
    final room =
        MediaQuery.sizeOf(context).width -
        rail -
        parts.marginOf(context) -
        buttons;
    if (title + FcSpace.x2 > room) return null;
    return RowTitle._(
      title: page.title,
      subtitle: subtitle,
      opens: opens,
      big: line(type.largeTitle, scaler),
      small: line(type.heading, least),
      bigSub: subtitle == null ? 0 : line(type.callout, scaler),
      smallSub: subtitle == null ? 0 : line(type.caption, least),
      width: math.max(
        title,
        subtitle == null
            ? 0
            : math.min(
                widthOf(subtitle, type.callout) + FcSpace.x6,
                room - FcSpace.x2,
              ),
      ),
      buttons: buttons,
      scaler: scaler,
    );
  }

  final String title;
  final String? subtitle;

  /// Whether an arrow shows that a tap opens something.
  final bool opens;

  /// Heights of the lines, large and in the small bar.
  final double big;
  final double small;
  final double bigSub;
  final double smallSub;

  /// Of the wider line, when it is large.
  final double width;

  /// What the buttons take at the other end.
  final double buttons;
  final TextScaler scaler;

  /// In one line with the buttons.
  double get _bigTop => math.max(FcSpace.x1, (barHeight - big) / 2);
  double get _smallTop => math.max(0, (barHeight - small - smallSub) / 2);

  /// Of the bar at rest, below the status bar.
  double get height => _bigTop + big + bigSub + FcSpace.x3;

  @override
  bool operator ==(Object other) =>
      other is RowTitle &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.opens == opens &&
      other.big == big &&
      other.small == small &&
      other.width == width &&
      other.buttons == buttons;

  @override
  int get hashCode =>
      Object.hash(title, subtitle, opens, big, small, width, buttons);
}

/// Paints [RowTitle], [done] of the way into the small bar.
class RowTitleView extends StatelessWidget {
  const RowTitleView(
    this.measures, {
    required this.page,
    required this.done,
    super.key,
  });

  final RowTitle measures;
  final FcPage page;
  final double done;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final m = measures;
    double at(double large, double small) => lerpDouble(large, small, done)!;
    final title = at(m.big, m.small);
    final subtitle = at(m.bigSub, m.smallSub);
    final top = at(m._bigTop, m._smallTop);
    // The tap has some air around the words, and at least 48. Two lines of large text
    // fill the small bar and leave less.
    final block = title + subtitle;
    final air = math.min(top, math.max<double>(FcSpace.x1, (48 - block) / 2));
    Widget arrow(double size) =>
        FcIconView(FcIcon.down, size: size, color: fc.colors.textSecondary);
    // The words keep their layout and only shrink on the screen, so that no
    // letter moves against its neighbors.
    Widget line(double top, double scale, List<Widget> children) =>
        PositionedDirectional(
          start: 0,
          top: top,
          child: Transform.scale(
            scale: scale,
            alignment: AlignmentDirectional.topStart.resolve(
              Directionality.of(context),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: m.width),
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        );
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: m.scaler),
      child: Padding(
        padding: EdgeInsets.only(top: top - air),
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: SizedBox(
            width: m.width + FcSpace.x2,
            height: block + 2 * air,
            child: TitleTap(
              page: page,
              builder: (context, onTap) => Semantics(
                header: true,
                button: onTap != null,
                child: FocusMark(
                  child: InkWell(
                    onTap: onTap,
                    customBorder: fc.shape.rounded(FcSpace.x3),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        line(air, title / m.big, [
                          Flexible(
                            child: NaturalText.label(
                              m.title,
                              maxLines: 1,
                              style: fc.type.largeTitle.copyWith(
                                color: fc.colors.text,
                              ),
                            ),
                          ),
                          if (m.opens && m.subtitle == null) arrow(28),
                        ]),
                        if (m.subtitle case final text?)
                          line(air + title, subtitle / m.bigSub, [
                            Flexible(
                              child: NaturalText.label(
                                text,
                                maxLines: 1,
                                style: fc.type.callout.copyWith(
                                  color: fc.colors.textSecondary,
                                ),
                              ),
                            ),
                            if (m.opens) arrow(18),
                          ]),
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
