import 'package:flutter/widgets.dart';

/// Distances. A gap that is not one of these is a mistake.
abstract final class FcSpace {
  static const double x1 = 4;
  static const double x2 = 8;
  static const double x3 = 12;
  static const double x4 = 16;
  static const double x5 = 20;
  static const double x6 = 24;
  static const double x8 = 32;
  static const double x12 = 48;

  /// Widest column of running text.
  static const double column = 720;

  /// Widest group of rows, form or sheet.
  static const double form = 640;
}

/// The width of the window, in the steps at which the layout changes.
enum FcWidth {
  /// Under 600: one pane, navigation at the bottom.
  compact,

  /// 600 to 839: one pane, navigation at the side on Android.
  medium,

  /// 840 to 1199: list and chat.
  expanded,

  /// From 1200: navigation, list, chat and details.
  large;

  /// The step of the window [context] is in. Rebuilds only when the size changes.
  static FcWidth of(BuildContext context) =>
      forWidth(MediaQuery.sizeOf(context).width);

  static FcWidth forWidth(double width) => switch (width) {
    < 600 => compact,
    < 840 => medium,
    < 1200 => expanded,
    _ => large,
  };

  bool operator >=(FcWidth other) => index >= other.index;

  /// Space between the edge of the screen and content.
  double get margin => this == compact ? FcSpace.x4 : FcSpace.x6;
}

/// Corner radii, by what they belong to.
///
/// Corners are concentric: something inside of a rounded container with a padding
/// has the radius of the container minus the padding, see [inner].
@immutable
final class FcShape {
  const FcShape._({
    required this.continuous,
    required this.group,
    required this.groupInner,
    required this.card,
    required this.well,
    required this.bubble,
    required this.composer,
    required this.sheet,
    required this.field,
  });

  static const ios = FcShape._(
    continuous: true,
    group: 26,
    groupInner: 0,
    card: 22,
    well: 12,
    bubble: 20,
    composer: 28,
    sheet: 38,
    field: 14,
  );

  static const material = FcShape._(
    continuous: false,
    group: 20,
    groupInner: 4,
    card: 16,
    well: 12,
    bubble: 20,
    composer: 28,
    sheet: 28,
    field: 16,
  );

  /// Whether corners have Apple's continuous curvature.
  final bool continuous;

  /// Outer corners of a group of rows.
  final double group;

  /// Corners between the rows of a group. 0 means that rows touch and are
  /// divided by a line.
  final double groupInner;

  final double card;
  final double well;
  final double bubble;
  final double composer;
  final double sheet;
  final double field;

  /// The radius of something inside of a container with the radius [outer].
  static double inner(double outer, double padding) =>
      (outer - padding).clamp(8, double.infinity);

  /// The platform's rounded rectangle.
  OutlinedBorder rounded(double radius, {BorderSide side = BorderSide.none}) =>
      corners(BorderRadius.circular(radius), side: side);

  /// Like [rounded], with a radius per corner.
  OutlinedBorder corners(
    BorderRadiusGeometry radius, {
    BorderSide side = BorderSide.none,
  }) => continuous
      ? RoundedSuperellipseBorder(borderRadius: radius, side: side)
      : RoundedRectangleBorder(borderRadius: radius, side: side);
}
