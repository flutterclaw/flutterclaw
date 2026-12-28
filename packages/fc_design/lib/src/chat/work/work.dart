import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../markdown/markdown.dart';
import '../quiet.dart';
import '../strings.dart';
import 'entry.dart';
import 'foldable.dart';
import 'quiet_line.dart';
import 'step_view.dart';
import 'thought.dart';

/// Everything the agent did before its answer, folded into "Worked for 18 s ·
/// 3 steps".
///
/// Pictures, files and receipts of approvals do not belong in here; the app shows
/// them outside.
class FcWork extends StatelessWidget {
  const FcWork({
    required this.id,
    required this.duration,
    required this.entries,
    this.failed = false,
    this.label,
    super.key,
  });

  /// Remembers inside of a transcript whether it is open.
  final Object id;
  final Duration duration;
  final List<FcWorkEntry> entries;

  /// Something failed and stayed failed.
  final bool failed;

  /// In place of the time and the number of steps.
  final String? label;

  @override
  Widget build(BuildContext context) => Foldable(
    id: id,
    header: (context, open, toggle) => QuietLine(
      label:
          label ??
          context.chatStrings.workedFor(
            duration,
            entries.whereType<FcStep>().length,
          ),
      failed: failed,
      open: open,
      onTap: toggle,
    ),
    body: (context) => WorkEntries(entries: entries),
  );
}

/// The entries below each other, connected by a line.
class WorkEntries extends StatelessWidget {
  const WorkEntries({required this.entries, super.key});

  final List<FcWorkEntry> entries;

  bool _parallel(int index) =>
      index >= 0 &&
      index < entries.length &&
      switch (entries[index]) {
        FcStep(:final parallel) => parallel,
        _ => false,
      };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (index, entry) in entries.indexed) ...[
        if (!_parallel(index) && _parallel(index + 1)) const _Together(),
        switch (entry) {
          FcStep() => FcWorkStep(
            step: entry,
            // Steps that ran at once do not follow each other.
            connected: index + 1 < entries.length && !_parallel(index + 1),
          ),
          FcThinking(:final id, :final text, :final stream, :final duration) =>
            WorkRail(
              connected: index + 1 < entries.length,
              top: duration == null ? 2 : _middle(context),
              symbol: _symbol(context, FcIcon.memory),
              child: duration == null
                  ? ThoughtText(text: text, stream: stream)
                  : FcThought(id: id, text: text!, duration: duration),
            ),
          FcInterimText(:final text) => WorkRail(
            connected: index + 1 < entries.length,
            symbol: _symbol(context, FcIcon.message),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: FcMarkdown(
                text: text,
                style: context.type.callout.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
          ),
        },
      ],
    ],
  );

  /// The line of a thought stands in the middle of a target.
  static double _middle(BuildContext context) {
    final style = context.type.callout;
    final line = MediaQuery.textScalerOf(context)
        .scale(style.fontSize! * style.height!);
    return math.max(6, (context.fc.target - line) / 2);
  }

  static Widget _symbol(BuildContext context, FcIcon icon) => FcIconView(
    icon,
    size: symbolSize(context, 18),
    color: context.colors.textSecondary,
  );
}

class _Together extends StatelessWidget {
  const _Together();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      start: WorkRail.indentOf(context),
      top: 6,
      bottom: 2,
    ),
    child: WholeWords(
      context.chatStrings.together,
      style: context.type.caption.copyWith(
        color: context.colors.textSecondary,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
