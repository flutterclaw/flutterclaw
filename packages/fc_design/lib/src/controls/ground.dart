import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';

/// Tells what is on a page or a sheet whether it is made of groups of rows. On
/// Android cards and fields have the color of the rows there, because a gray on
/// the gray of such a page looks like something that is turned off.
class OnGroups extends InheritedWidget {
  const OnGroups({required this.isOn, required super.child, super.key});

  final bool isOn;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OnGroups>()?.isOn ?? false;

  @override
  bool updateShouldNotify(OnGroups oldWidget) => isOn != oldWidget.isOn;
}

/// Tells a well or a field that it stands on a card or in a row.
class InCard extends InheritedWidget {
  const InCard({required super.child, super.key});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InCard>() != null;

  @override
  bool updateShouldNotify(InCard oldWidget) => false;
}

/// The colors of Android that depend on what a thing lies on.
extension Ground on BuildContext {
  /// What the cards and rows of this page lie on.
  Color get pageBelow => OnGroups.of(this) ? colors.groupedPage : colors.page;

  /// Of a card.
  Color get cardColor => OnGroups.of(this) ? colors.card : colors.well;

  /// Of a well: lower than a card, and the same as one directly on the page.
  Color get wellColor => InCard.of(this) ? pageBelow : cardColor;

  /// Of a field at rest.
  Color get fieldColor => switch ((InCard.of(this), OnGroups.of(this))) {
    (true, _) => colors.onCard(pageBelow).fill,
    (false, true) => colors.card,
    (false, false) => colors.fill,
  };
}
