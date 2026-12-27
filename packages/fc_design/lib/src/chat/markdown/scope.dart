import 'package:flutter/widgets.dart';

/// What the parts of a Markdown text need to know about it.
class MarkdownScope extends InheritedWidget {
  const MarkdownScope({
    required this.style,
    required super.child,
    this.onLink,
    super.key,
  });

  /// Of running text, with its color.
  final TextStyle style;
  final ValueChanged<Uri>? onLink;

  static MarkdownScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownScope>()!;

  /// The callbacks are looked up when they are needed, so new closures do not
  /// rebuild anything.
  @override
  bool updateShouldNotify(MarkdownScope oldWidget) => style != oldWidget.style;

  static MarkdownScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MarkdownScope>();
}

/// Follows the links of every Markdown text below it that has nothing else for
/// them, such as what an agent says between two steps.
class FcLinks extends InheritedWidget {
  const FcLinks({required this.onLink, required super.child, super.key});

  final ValueChanged<Uri> onLink;

  /// The callback is looked up when it is needed.
  @override
  bool updateShouldNotify(FcLinks oldWidget) => false;

  static ValueChanged<Uri>? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FcLinks>()?.onLink;
}
