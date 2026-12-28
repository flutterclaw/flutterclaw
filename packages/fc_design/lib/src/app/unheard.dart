import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Forgets what a screen reader was told about [child] once it cannot be heard any
/// more, because something else covers it or stands in its place, and when it moves
/// to another place in the tree.
///
/// Flutter 3.50 leaves such a part connected to the nodes around it. When something
/// changes in it, or when it moves, the next update of the semantics fails and the
/// screen reader goes on with what is not on the screen any more.
class FcUnheard extends SingleChildRenderObjectWidget {
  const FcUnheard({required this.isUnheard, super.key, super.child});

  final bool isUnheard;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderUnheard(isUnheard);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderUnheard).isUnheard = isUnheard;
}

class _RenderUnheard extends RenderProxyBox {
  _RenderUnheard(this._isUnheard);

  bool _isUnheard;
  set isUnheard(bool value) {
    if (value == _isUnheard) return;
    _isUnheard = value;
    if (value) clearSemantics();
  }

  @override
  void detach() {
    clearSemantics();
    super.detach();
  }
}
