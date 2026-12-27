import 'package:flutter/widgets.dart';

import '../../app/bar_item.dart';
import '../../app/strings.dart';
import '../../foundation/theme.dart';
import 'overlay.dart';
import 'sheet_route.dart';

/// Opens a sheet over the page.
///
/// [initial] is the share of the height it opens with. It [expands] to the full
/// height when it is pulled up or its content is scrolled; the content must
/// contain one scroll view without a controller of its own. A sheet that does not
/// scroll is as high as its content.
///
/// Pulling it down, a tap outside, Escape and Back close it.
Future<T?> showFcSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  bool scrolls = true,
  double initial = 0.5,
  bool expands = true,
  List<FcBarItem> items = const [],
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    SheetRoute<T>(
      builder: builder,
      title: title,
      scrolls: scrolls,
      initial: initial,
      expands: expands,
      items: items,
      motion: context.fc.motion,
      surroundings: Surroundings.of(context, navigator),
      closeLabel: context.strings.close,
    ),
  );
}
