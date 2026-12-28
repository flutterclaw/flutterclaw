import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'attempt.dart';

/// Things to do one after the other, on this phone or on another machine.
class Steps extends StatelessWidget {
  const Steps(this.children, {super.key});

  final List<StepItem> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, step) in children.indexed) ...[
        if (index > 0) const SizedBox(height: FcSpace.x5),
        _NumberedStep(number: index + 1, step: step),
      ],
    ],
  );
}

final class StepItem {
  const StepItem(this.text, [this.child]);

  final String text;

  /// What belongs to the step: something to copy, a control, a card.
  final Widget? child;
}

class _NumberedStep extends StatelessWidget {
  const _NumberedStep({required this.number, required this.step});

  final int number;
  final StepItem step;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox.square(
          // As large as the number in it needs.
          dimension: MediaQuery.textScalerOf(context)
              .scale(FcSpace.x6 + FcSpace.x1),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.accentContainer,
              shape: const CircleBorder(),
            ),
            child: Center(
              child: Text(
                context.words.number(number),
                style: type.headline.copyWith(color: colors.onAccentContainer),
              ),
            ),
          ),
        ),
        const SizedBox(width: FcSpace.x3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: FcSpace.x1),
                child: Text(
                  step.text,
                  style: type.body.copyWith(color: colors.text),
                ),
              ),
              if (step.child case final child?) ...[
                const SizedBox(height: FcSpace.x3),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Something to type on another machine: a command, an address, a key. One tap
/// copies it.
class CopyLine extends StatelessWidget {
  const CopyLine(
    this.text, {
    this.label,
    this.isLarge = false,
    this.isSecret = false,
    super.key,
  });

  final String text;

  /// What it is, above the text.
  final String? label;

  /// For an address that somebody reads on this screen and types elsewhere.
  final bool isLarge;

  /// Whether a key or a code is in it.
  final bool isSecret;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final colors = context.colors;
    final label = this.label;
    const padding = EdgeInsetsDirectional.only(
      start: FcSpace.x4,
      top: FcSpace.x1,
      bottom: FcSpace.x1,
      end: FcSpace.x1,
    );
    final content = Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (label != null)
                  Text(
                    label,
                    style: type.footnote.copyWith(color: colors.textSecondary),
                  ),
                // A command reads the same in every language.
                if (isLarge)
                  // In one line, as somebody types it.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      text,
                      maxLines: 1,
                      textDirection: TextDirection.ltr,
                      style: type.title.copyWith(
                        color: colors.text,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  )
                else
                  Text(
                    text,
                    textDirection: TextDirection.ltr,
                    style: type.code.copyWith(color: colors.text),
                  ),
              ],
            ),
          ),
        ),
        FcIconButton(
          icon: FcIcon.copy,
          label: label == null
              ? context.words.appCopy
              : context.words.machinesCopyWhat(label),
          onPressed: () => copyText(context, text, isSecret: isSecret),
        ),
      ],
    );
    // On the grouped pages of iOS a well has the color of the page.
    return context.fc.isApple && !InCard.of(context)
        ? FcCard(padding: padding, child: content)
        : FcWell(padding: padding, child: content);
  }
}
