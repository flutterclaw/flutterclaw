import 'package:flutter/rendering.dart';

/// Paints [object] and all that is in it again, with or without shadows.
void repaintAll(RenderObject object) {
  object.markNeedsPaint();
  // A box keeps the shadows it was first painted with, until it gets another
  // decoration.
  if (object case RenderDecoratedBox(:final decoration)) {
    object
      ..decoration = const BoxDecoration()
      ..decoration = decoration;
  }
  object.visitChildren(repaintAll);
}
