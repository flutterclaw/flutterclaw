import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// What a page about one thing begins with: its picture, its name, more about it
/// and how it is.
class PageHead extends StatelessWidget {
  const PageHead({
    required this.title,
    this.icon,
    this.art,
    this.subtitle,
    this.state,
    this.tone = FcTone.neutral,
    this.nameKey,
    super.key,
  });

  final FcIcon? icon;

  /// In place of [icon]: the sign of a company or a messenger, [artSize] large.
  final Widget? art;
  static const double artSize = 72;

  final String title;
  final String? subtitle;
  final String? state;
  final FcTone tone;

  /// Of [title]. See `NameInBar`.
  final Key? nameKey;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final margin = FcWidth.of(context).margin + FcSpace.x2;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, FcSpace.x2),
      child: Column(
        children: [
          if (icon case final icon?) FcEmblem(icon) else ?art,
          const SizedBox(height: FcSpace.x4),
          Semantics(
            header: true,
            child: FcBalancedText(
              key: nameKey,
              title,
              // A title grows less than the text below it, like those of the
              // system: a name is one word, which would be torn.
              style: (hasHugeText(context) ? fc.type.headline : fc.type.title)
                  .copyWith(color: fc.colors.text),
            ),
          ),
          if (subtitle case final subtitle? when subtitle.isNotEmpty) ...[
            const SizedBox(height: FcSpace.x1),
            FcBalancedText(
              subtitle,
              style: fc.type.callout.copyWith(color: fc.colors.textSecondary),
            ),
          ],
          if (state case final state?) ...[
            const SizedBox(height: FcSpace.x2),
            FcStatus(tone: tone, label: state, textAlign: TextAlign.center),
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
