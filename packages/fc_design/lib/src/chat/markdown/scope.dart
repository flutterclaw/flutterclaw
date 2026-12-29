import 'package:flutter/foundation.dart';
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

/// Fetches the pictures from the web for every Markdown text below it. Without it
/// they are links.
class FcWebPictures extends InheritedWidget {
  const FcWebPictures({required this.imageOf, required super.child, super.key});

  /// The picture at an address. Nothing is fetched before it is shown.
  final ImageProvider Function(Uri address) imageOf;

  @override
  bool updateShouldNotify(FcWebPictures oldWidget) => false;

  static ImageProvider Function(Uri address)? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FcWebPictures>()?.imageOf;
}

/// Which pictures from the web a Markdown text may load.
///
/// Loading one tells its site that somebody reads here, and what is in its
/// address. The user agrees to all pictures of a text at once.
class PictureScope extends InheritedWidget {
  const PictureScope({
    required this.free,
    required this.waiting,
    required this.isAgreed,
    required this.isWritten,
    required this.onAgree,
    required super.child,
    super.key,
  });

  /// Those that need nobody's word.
  final Set<Uri> free;

  /// How many others there are.
  final int waiting;
  final bool isAgreed;

  /// Before the text has ended nobody knows which ones are free.
  final bool isWritten;
  final VoidCallback onAgree;

  bool mayLoad(Uri address) =>
      isWritten && (isAgreed || free.contains(address));

  @override
  bool updateShouldNotify(PictureScope oldWidget) =>
      isAgreed != oldWidget.isAgreed ||
      isWritten != oldWidget.isWritten ||
      waiting != oldWidget.waiting ||
      !setEquals(free, oldWidget.free);

  static PictureScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PictureScope>()!;
}
