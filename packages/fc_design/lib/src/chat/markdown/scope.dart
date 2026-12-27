import 'package:flutter/widgets.dart';

import '../../controls/action.dart';

/// Shows the picture at an address. Null shows its description as a link.
typedef FcImageBuilder = Widget? Function(
  BuildContext context,
  Uri address,
  String description,
);

/// What the parts of a Markdown text need to know about it.
class MarkdownScope extends InheritedWidget {
  const MarkdownScope({
    required this.style,
    required super.child,
    this.onLink,
    this.linkActions,
    this.image,
    super.key,
  });

  /// Of running text, with its color.
  final TextStyle style;
  final ValueChanged<Uri>? onLink;

  /// Entries of the menu of a link, after "Open" and "Copy".
  final List<FcAction> Function(Uri address)? linkActions;
  final FcImageBuilder? image;

  static MarkdownScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownScope>()!;

  /// The callbacks are looked up when they are needed, so new closures do not
  /// rebuild anything.
  @override
  bool updateShouldNotify(MarkdownScope oldWidget) => style != oldWidget.style;

  static MarkdownScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MarkdownScope>();
}
