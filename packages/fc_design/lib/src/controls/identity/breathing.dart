import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows its child larger or smaller whenever [steps] tells. Only paints: a widget
/// that is built again would let the whole page around it be painted too, and one
/// that has a layer of its own would give one to each row of a list.
class Breathing extends SingleChildRenderObjectWidget {
  const Breathing({
    required this.steps,
    required this.scale,
    required super.child,
    super.key,
  });

  final Listenable steps;
  final double Function() scale;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderBreathing(steps, scale);

  @override
  void updateRenderObject(BuildContext context, RenderBreathing renderObject) =>
      renderObject
        ..steps = steps
        ..scale = scale;
}

class RenderBreathing extends RenderProxyBox {
  RenderBreathing(this._steps, this._scale);

  Listenable _steps;
  set steps(Listenable value) {
    if (value == _steps) return;
    if (attached) {
      _steps.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _steps = value;
    markNeedsPaint();
  }

  double Function() _scale;
  set scale(double Function() value) {
    _scale = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _steps.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _steps.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  Matrix4 get _transform {
    final center = size.center(Offset.zero);
    final factor = _scale();
    return Matrix4.translationValues(center.dx, center.dy, 0)
      ..scaleByDouble(factor, factor, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: this.layer is TransformLayer
          ? this.layer! as TransformLayer
          : null,
    );
    this.layer = layer;
  }
}
