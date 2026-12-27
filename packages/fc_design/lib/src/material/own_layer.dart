import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Gives its child a layer of its own while [enabled] and none otherwise, without
/// building it again. For something that moves only at times: one layer for each
/// row of a list would cost more than it saves.
class OwnLayer extends SingleChildRenderObjectWidget {
  const OwnLayer({required this.enabled, super.child, super.key});

  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderOwnLayer()..enabled = enabled;

  @override
  void updateRenderObject(BuildContext context, RenderOwnLayer renderObject) =>
      renderObject.enabled = enabled;
}

class RenderOwnLayer extends RenderProxyBox {
  /// Begins without a layer: what says at its birth that it has one must not
  /// give it up before it was painted.
  bool _enabled = false;

  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => _enabled;

  /// What the child looked like in the last frame, or null if it had no layer
  /// then. The caller disposes it.
  ui.Image? picture(double pixelRatio) {
    final layer = this.layer;
    return _enabled && layer is OffsetLayer && !size.isEmpty
        ? layer.toImageSync(Offset.zero & size, pixelRatio: pixelRatio)
        : null;
  }
}
