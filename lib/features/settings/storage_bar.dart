import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Shares of a whole as one bar. It shows the proportions; the figures are said
/// by the rows below it, which is why screen readers pass over it.
class StorageBar extends StatelessWidget {
  const StorageBar({required this.parts, super.key});

  /// Those with nothing in them are left out.
  final List<({int bytes, Color color})> parts;

  /// The smallest share still to be seen next to a large one.
  static const double _sliver = 0.015;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final part in parts)
        if (part.bytes > 0) part,
    ];
    final total = shown.fold(0, (sum, part) => sum + part.bytes);
    final radius = BorderRadius.circular(FcSpace.x2);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(
          height: FcSpace.x4,
          child: total == 0
              ? ColoredBox(color: context.colors.fill)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: FcSpace.x1 / 2,
                  children: [
                    for (final part in shown)
                      Expanded(
                        flex: ((part.bytes / total).clamp(_sliver, 1) * 10000)
                            .round(),
                        child: ColoredBox(color: part.color),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The mark that ties a row to its share of the bar.
class StorageSwatch extends StatelessWidget {
  const StorageSwatch(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: FcSpace.x6,
    child: Center(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: color,
          shape: context.fc.shape.rounded(FcSpace.x1),
        ),
        child: const SizedBox.square(dimension: FcSpace.x3),
      ),
    ),
  );
}
