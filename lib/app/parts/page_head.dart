import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// What a page about one thing begins with: its picture, its name, more about it
/// and how it is.
class PageHead extends StatelessWidget {
  const PageHead({
    required this.icon,
    required this.title,
    this.subtitle,
    this.state,
    this.tone = FcTone.neutral,
    super.key,
  });

  final FcIcon icon;
  final String title;
  final String? subtitle;
  final String? state;
  final FcTone tone;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final margin = FcWidth.of(context).margin + FcSpace.x2;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, FcSpace.x2),
      child: Column(
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: fc.colors.accentContainer,
              shape: fc.shape.rounded(fc.shape.card),
            ),
            child: SizedBox.square(
              dimension: 80,
              child: Center(
                child: FcIconView(
                  icon,
                  size: 40,
                  color: fc.colors.onAccentContainer,
                ),
              ),
            ),
          ),
          const SizedBox(height: FcSpace.x4),
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: fc.type.title.copyWith(color: fc.colors.text),
            ),
          ),
          if (subtitle case final subtitle? when subtitle.isNotEmpty) ...[
            const SizedBox(height: FcSpace.x1),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: fc.type.callout.copyWith(color: fc.colors.textSecondary),
            ),
          ],
          if (state case final state?) ...[
            const SizedBox(height: FcSpace.x2),
            FcStatus(tone: tone, label: state),
          ],
        ],
      ),
    );
  }
}

/// Content between two groups of rows, with their margins.
class Inset extends StatelessWidget {
  const Inset({required this.child, this.top = 0, super.key});

  final Widget child;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      top,
      FcWidth.of(context).margin,
      0,
    ),
    child: child,
  );
}
