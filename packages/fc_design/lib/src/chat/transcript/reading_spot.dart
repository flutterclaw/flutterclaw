import 'package:flutter/rendering.dart';

/// A place inside of a message that must not move on the screen while the
/// message changes its size.
final class ReadingSpot {
  ReadingSpot._(this._box, this._item, this._fraction, this.y);

  /// Looks for the line that is being read.
  ///
  /// With the [sameWidth] something in the message has grown, like a picture that
  /// arrived. Then the first piece that begins in view is what stays. With another
  /// width every piece changes its height, and the piece at the [line] stays, at
  /// the same share of its height.
  static ReadingSpot? find(
    RenderBox item, {
    required double line,
    required double end,
    required bool sameWidth,
    required double y,
  }) {
    (RenderBox, double)? cut;
    (RenderBox, double)? below;

    bool visit(RenderBox box, double top) {
      if (!box.hasSize || box.size.isEmpty || top + box.size.height <= line) {
        return false;
      }
      if (top >= end) return true;
      final children = <RenderBox>[];
      if (box is! RenderParagraph) {
        box.visitChildren((child) {
          if (child is RenderBox) children.add(child);
        });
      }
      if (children.isEmpty) {
        if (top >= line) {
          below = (box, top);
          return true;
        }
        cut ??= (box, top);
        return !sameWidth;
      }
      for (final child in children) {
        final transform = Matrix4.identity();
        box.applyPaintTransform(child, transform);
        final offset = MatrixUtils.transformPoint(transform, Offset.zero).dy;
        if (visit(child, top + offset)) return true;
      }
      return false;
    }

    visit(item, 0);
    final found = sameWidth ? below ?? cut : cut ?? below;
    if (found == null) return null;
    final (box, top) = found;
    final fraction = sameWidth || top >= line
        ? 0.0
        : (line - top) / box.size.height;
    return ReadingSpot._(
      box,
      item,
      fraction,
      y + top + fraction * box.size.height,
    );
  }

  final RenderBox _box;
  final RenderBox _item;
  final double _fraction;

  /// Where the place was on the screen.
  final double y;

  /// Whether the piece is still part of the message.
  bool get exists {
    if (!_box.attached || !_box.hasSize) return false;
    RenderObject? parent = _box;
    while (parent != null && parent != _item) {
      parent = parent.parent;
    }
    return parent != null;
  }

  /// How much of the piece is below the place now.
  double get remaining => _box.hasSize ? (1 - _fraction) * _box.size.height : 0;

  /// The place inside of the message as it is now.
  double get offset =>
      MatrixUtils.transformPoint(_box.getTransformTo(_item), Offset.zero).dy +
      _fraction * _box.size.height;
}
