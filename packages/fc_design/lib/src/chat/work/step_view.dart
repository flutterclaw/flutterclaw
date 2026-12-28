import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/tappable.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import 'detail_view.dart';
import 'entry.dart';
import 'foldable.dart';
import 'time_text.dart';

/// One step: what, about what, where, how long, and on a tap its input and output.
class FcWorkStep extends StatelessWidget {
  const FcWorkStep({required this.step, this.connected = false, super.key});

  final FcStep step;

  /// Draws a line down to the step that came after it.
  final bool connected;

  @override
  Widget build(BuildContext context) => WorkRail(
    connected: connected,
    symbol: _symbol(context),
    child: step.details.isEmpty
        ? MergeSemantics(
            child: Semantics(
              container: true,
              button: step.onOpen == null ? null : true,
              onTap: step.onOpen,
              child: step.onOpen == null
                  ? _title(context, null)
                  : TappableSurface(
                      color: context.colors.page.withValues(alpha: 0),
                      radius: FcSpace.x2,
                      onTap: step.onOpen,
                      child: _title(context, null),
                    ),
            ),
          )
        : Foldable(
            id: step.id,
            onUnfold: step.onUnfold,
            header: (context, open, toggle) => MergeSemantics(
              child: Semantics(
                container: true,
                button: true,
                expanded: open,
                onTap: toggle,
                onTapHint: open
                    ? context.strings.collapse
                    : context.strings.expand,
                child: TappableSurface(
                  color: context.colors.page.withValues(alpha: 0),
                  radius: FcSpace.x2,
                  onTap: toggle,
                  child: _title(context, open),
                ),
              ),
            ),
            body: (context) => Padding(
              padding: const EdgeInsets.only(top: FcSpace.x1, bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: FcSpace.x2,
                children: [
                  for (final (index, detail) in step.details.indexed)
                    DetailView(detail: detail, id: (step.id, index)),
                ],
              ),
            ),
          ),
  );

  Widget _symbol(BuildContext context) {
    final colors = context.colors;
    return switch (step.state) {
      FcStepState.running => FcSpinner(
        size: symbolSize(context, 16),
        color: colors.textSecondary,
      ),
      FcStepState.failed => FcIconView(
        FcIcon.failed,
        size: symbolSize(context, 18),
        color: colors.tone(FcTone.danger).ink,
      ),
      FcStepState.skipped => FcIconView(
        step.icon,
        size: symbolSize(context, 18),
        color: colors.textTertiary,
      ),
      FcStepState.done => FcIconView(
        step.icon,
        size: symbolSize(context, 18),
        color: colors.textSecondary,
      ),
    };
  }

  Widget _title(BuildContext context, bool? open) {
    final colors = context.colors;
    final type = context.type;
    final words = context.chatStrings;
    final quiet = type.footnote.copyWith(color: colors.textSecondary);
    final state = switch (step.state) {
      FcStepState.running => words.stepRunning,
      FcStepState.failed => words.stepFailed,
      FcStepState.skipped => words.stepSkipped,
      FcStepState.done => null,
    };
    final failed = step.state == FcStepState.failed;
    final before = [?step.target];
    final outcome = [
      // Nothing else tells these two apart from a step that is done.
      if (failed || step.state == FcStepState.skipped) state!,
      ?step.result,
    ];
    final after = [?step.place];
    final around = Directionality.of(context);
    final facts = factsInOwnOrder([...before, ...outcome, ...after], around);
    // [count] of the facts from [first] on, and the dot after them.
    String join(int first, int count) => [
      for (final (index, fact) in facts.indexed.skip(first).take(count)) ...[
        fact,
        if (index < facts.length - 1) ' · ',
      ],
    ].join();
    return Semantics(
      value: step.state == FcStepState.running ? state : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NaturalText.label(
                    step.label,
                    style: type.callout.copyWith(
                      color: step.state == FcStepState.skipped
                          ? colors.textSecondary
                          : colors.text,
                    ),
                  ),
                  if (before.isNotEmpty ||
                      outcome.isNotEmpty ||
                      after.isNotEmpty)
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: join(0, before.length)),
                          TextSpan(
                            text: join(before.length, outcome.length),
                            style: failed
                                ? TextStyle(
                                    color: colors.tone(FcTone.danger).ink,
                                  )
                                : null,
                          ),
                          TextSpan(
                            text: join(
                              before.length + outcome.length,
                              after.length,
                            ),
                          ),
                        ],
                      ),
                      maxLines: open ?? false ? null : 3,
                      overflow: open ?? false ? null : TextOverflow.ellipsis,
                      style: quiet,
                    ),
                ],
              ),
            ),
            const SizedBox(width: FcSpace.x2),
            // On the line of the label, in its height.
            SizedBox(
              height: MediaQuery.textScalerOf(context)
                  .scale(type.callout.fontSize! * type.callout.height!),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TimeText(
                    since: step.state == FcStepState.running
                        ? step.startedAt
                        : null,
                    duration: step.duration,
                    style: quiet,
                  ),
                  if (open != null)
                    FoldArrow(open: open)
                  else if (step.onOpen != null)
                    FcIconView(
                      FcIcon.next,
                      size: arrowSize(context, material: 16),
                      color: colors.textSecondary,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A symbol in the margin, content next to it, and a line down to the next one.
class WorkRail extends StatelessWidget {
  const WorkRail({
    required this.symbol,
    required this.child,
    this.connected = false,
    this.top = 6,
    super.key,
  });

  final Widget? symbol;
  final Widget child;
  final bool connected;

  /// The space above the first line of [child].
  final double top;

  /// How far the content is from the margin.
  static double indentOf(BuildContext context) => symbolSize(context, 20) + 10;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final width = symbolSize(context, 20);
    final line = MediaQuery.textScalerOf(context)
        .scale(type.callout.fontSize! * type.callout.height!);
    return Stack(
      children: [
        if (connected)
          PositionedDirectional(
            start: width / 2 - 0.5,
            top: top + line / 2 + width / 2 + 3,
            bottom: width / 2 - line / 2 - 3,
            width: 1,
            child: ColoredBox(color: context.colors.line),
          ),
        if (symbol != null)
          PositionedDirectional(
            start: 0,
            top: top,
            width: width,
            height: line,
            child: ExcludeSemantics(child: Center(child: symbol)),
          ),
        Padding(
          padding: EdgeInsetsDirectional.only(start: width + 10),
          child: child,
        ),
      ],
    );
  }
}
