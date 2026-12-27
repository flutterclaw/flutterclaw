import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Tells the size of its child after the frame in which it changed.
class ReportSize extends SingleChildRenderObjectWidget {
  const ReportSize({required this.onSize, super.child, super.key});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportSize(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    // The class is private because nobody else needs it.
    // ignore: library_private_types_in_public_api
    _RenderReportSize renderObject,
  ) => renderObject.onSize = onSize;
}

class _RenderReportSize extends RenderProxyBox {
  _RenderReportSize(this.onSize);

  ValueChanged<Size> onSize;
  Size? _told;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _told) return;
    final now = _told = size;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && now == _told) onSize(now);
    });
  }
}
