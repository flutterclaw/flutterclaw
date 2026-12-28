import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Columns of one series over days, with the highest value written at its
/// height. A tap or a drag picks a day; screen readers step through the days.
class UsageChart extends StatelessWidget {
  const UsageChart({
    required this.values,
    required this.label,
    required this.valueLabel,
    required this.scaleLabel,
    required this.startLabel,
    required this.endLabel,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final List<int> values;

  /// What is shown, for screen readers.
  final String label;

  /// One day in words, for screen readers.
  final String Function(int index) valueLabel;

  /// The highest value, written on the top line.
  final String scaleLabel;
  final String startLabel;
  final String endLabel;

  /// The picked day, or null.
  final int? selected;
  final ValueChanged<int?> onSelected;

  static const double _height = FcSpace.x12 * 3;

  void _pick(double x, double width, bool isRtl) {
    final share = (isRtl ? width - x : x) / width;
    onSelected((share * values.length).floor().clamp(0, values.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final highest = values.fold(0, (max, value) => value > max ? value : max);
    final caption = context.type.caption.copyWith(color: colors.textSecondary);
    final current = selected ?? values.length - 1;
    return Semantics(
      container: true,
      label: label,
      value: valueLabel(current),
      increasedValue: current + 1 < values.length
          ? valueLabel(current + 1)
          : null,
      decreasedValue: current > 0 ? valueLabel(current - 1) : null,
      onIncrease: current + 1 < values.length
          ? () => onSelected(current + 1)
          : null,
      onDecrease: current > 0 ? () => onSelected(current - 1) : null,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x1,
        children: [
          WholeWords(scaleLabel, style: caption),
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  _pick(details.localPosition.dx, box.maxWidth, isRtl),
              onHorizontalDragUpdate: (details) =>
                  _pick(details.localPosition.dx, box.maxWidth, isRtl),
              child: CustomPaint(
                size: Size(box.maxWidth, _height),
                painter: _Columns(
                  values: values,
                  highest: highest,
                  selected: selected,
                  color: colors.accent,
                  line: colors.line,
                  isRtl: isRtl,
                  radius: FcSpace.x1,
                ),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              WholeWords(startLabel, style: caption),
              WholeWords(endLabel, style: caption),
            ],
          ),
        ],
      ),
    );
  }
}

class _Columns extends CustomPainter {
  const _Columns({
    required this.values,
    required this.highest,
    required this.selected,
    required this.color,
    required this.line,
    required this.isRtl,
    required this.radius,
  });

  final List<int> values;
  final int highest;
  final int? selected;
  final Color color;
  final Color line;
  final bool isRtl;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (final y in [0.5, size.height / 2, size.height - 0.5]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    if (highest == 0) return;
    final slot = size.width / values.length;
    final gap = slot > FcSpace.x3 ? FcSpace.x1 : FcSpace.x1 / 2;
    final width = (slot - gap).clamp(1.0, FcSpace.x8);
    final picked = selected;
    for (var i = 0; i < values.length; i++) {
      if (values[i] == 0) continue;
      final at = isRtl ? values.length - 1 - i : i;
      // A day with little use still shows.
      final height = (size.height * values[i] / highest).clamp(
        2.0,
        size.height,
      );
      final left = slot * at + (slot - width) / 2;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(left, size.height - height, width, height),
          topLeft: Radius.circular(radius),
          topRight: Radius.circular(radius),
        ),
        Paint()
          ..color = picked == null || picked == i
              ? color
              : color.withValues(alpha: 0.35),
      );
    }
  }

  @override
  bool shouldRepaint(_Columns old) =>
      old.selected != selected ||
      old.color != color ||
      old.line != line ||
      old.isRtl != isRtl ||
      old.highest != highest ||
      !identical(old.values, values);
}
