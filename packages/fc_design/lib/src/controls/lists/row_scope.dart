import 'package:flutter/widgets.dart';

import '../action.dart';

/// Tells a row where in its group it stands, which decides its corners and
/// whether a line follows.
class RowScope extends InheritedWidget {
  const RowScope({
    required super.child,
    this.first,
    this.last,
    this.detached = false,
    this.swipe = const [],
    super.key,
  });

  /// Null outside of a group.
  final bool? first;
  final bool? last;

  /// Being swiped: it leaves the group and gets all of its corners.
  final bool detached;

  /// What a swipe offers, so that the row can offer it to those who cannot swipe.
  final List<FcAction> swipe;

  static RowScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowScope>();

  @override
  bool updateShouldNotify(RowScope oldWidget) =>
      first != oldWidget.first ||
      last != oldWidget.last ||
      detached != oldWidget.detached ||
      swipe != oldWidget.swipe;
}
