import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';

/// The shape of what is about to appear. Stands still: a shimmer costs energy and
/// makes a wait feel longer.
class FcSkeleton extends StatelessWidget {
  /// [count] rows, for a list.
  const FcSkeleton.rows(int count, {this.leading = true, super.key})
    : _count = count,
      _text = false;

  /// [count] lines of running text, the last one shorter.
  const FcSkeleton.text(int count, {super.key})
    : _count = count,
      _text = true,
      leading = false;

  final int _count;
  final bool _text;

  /// Whether the rows start with a circle.
  final bool leading;

  // Shares of the width that look like words. The same ones every time, so that
  // nothing jumps when the page is built again.
  static const _long = [0.86, 0.94, 0.78, 0.90, 0.82];
  static const _short = [0.42, 0.55, 0.36, 0.48];

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.strings.busy,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _count; i++)
          // Fades out towards the end: nobody knows yet how many there are.
          Opacity(
            opacity: _text ? 1 : (1 - i / (_count + 1)).clamp(0.2, 1),
            child: _text ? _line(context, i) : _row(context, i),
          ),
      ],
    ),
  );

  Widget _line(BuildContext context, int index) {
    final style = context.type.reading;
    final size = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    final last = index == _count - 1 && _count > 1;
    return SizedBox(
      height: size * style.height!,
      child: _Bar(
        height: size * 0.7,
        share: last ? 0.45 : _long[index % _long.length],
      ),
    );
  }

  Widget _row(BuildContext context, int index) {
    final fc = context.fc;
    final size = MediaQuery.textScalerOf(context).scale(fc.type.body.fontSize!);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x4,
        vertical: FcSpace.x3,
      ),
      child: Row(
        spacing: FcSpace.x3,
        children: [
          if (leading)
            SizedBox.square(
              dimension: 40,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fc.colors.fill,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          Expanded(
            child: Column(
              spacing: FcSpace.x2,
              children: [
                _Bar(height: size * 0.75, share: _short[index % _short.length]),
                _Bar(height: size * 0.6, share: _long[index % _long.length]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.height, required this.share});

  final double height;
  final double share;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: FractionallySizedBox(
      widthFactor: share,
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: context.colors.fill,
            shape: const StadiumBorder(),
          ),
        ),
      ),
    ),
  );
}
