import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import 'row_surface_apple.dart';
import 'row_surface_material.dart';

/// The background of one row in a section, for content that `FcRow` cannot show:
/// a text field, a slider, a chart.
class FcRowSurface extends StatelessWidget {
  const FcRowSurface({
    required this.child,
    this.padding,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.separatorInset,
    super.key,
  });

  final Widget child;

  /// Null for that of a row of text.
  final EdgeInsetsGeometry? padding;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  /// Where the line below the row starts on iOS. Defaults to the text of a row
  /// without an icon.
  final double? separatorInset;

  @override
  Widget build(BuildContext context) => Semantics(
    // Read after the header above it, and not as a part of the page.
    container: true,
    child: RowSurface(
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      builder: (context, separator) {
        final content = Padding(
          padding:
              padding ??
              const EdgeInsets.symmetric(
                horizontal: FcSpace.x4,
                vertical: FcSpace.x3,
              ),
          child: child,
        );
        if (separator == BorderSide.none) return content;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _InsetLine(
            separator,
            start: separatorInset ?? FcSpace.x4,
            end: FcSpace.x4,
            direction: Directionality.of(context),
          ),
          child: content,
        );
      },
    ),
  );
}

/// The background of a row in the material of the platform.
///
/// Says nothing to screen readers: the row knows what it is.
class RowSurface extends StatelessWidget {
  const RowSurface({
    required this.builder,
    this.onTap,
    this.selected = false,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;

  /// Builds the content with the line that belongs below it.
  final Widget Function(BuildContext context, BorderSide separator) builder;

  @override
  Widget build(BuildContext context) =>
      context.fc.isApple ? AppleRowSurface(this) : MaterialRowSurface(this);
}

class _InsetLine extends Decoration {
  const _InsetLine(
    this.side, {
    required this.start,
    required this.end,
    required this.direction,
  });

  final BorderSide side;
  final double start;
  final double end;
  final TextDirection direction;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _InsetLinePainter(this);
}

class _InsetLinePainter extends BoxPainter {
  _InsetLinePainter(this.line);

  final _InsetLine line;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size!;
    final ltr = line.direction == TextDirection.ltr;
    canvas.drawRect(
      Rect.fromLTRB(
        ltr ? line.start : line.end,
        size.height - line.side.width,
        size.width - (ltr ? line.end : line.start),
        size.height,
      ).shift(offset),
      Paint()..color = line.side.color,
    );
  }
}
