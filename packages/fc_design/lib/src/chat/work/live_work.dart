import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/button.dart';
import '../../controls/identity/agent_orb.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'entry.dart';
import 'foldable.dart';
import 'time_text.dart';
import 'work.dart';

/// The one line that says what the agent does right now, "Checking your calendar ·
/// 12 s", with a button that stops it. A tap shows what it did before.
class FcLiveWork extends StatelessWidget {
  const FcLiveWork({
    required this.label,
    this.startedAt,
    this.onStop,
    this.place,
    this.entries = const [],
    this.id,
    super.key,
  });

  /// What it does now, in the present tense.
  final String label;

  /// When the current step began.
  final DateTime? startedAt;

  /// Null if it cannot be stopped from here.
  final VoidCallback? onStop;

  /// The machine, if there are several.
  final String? place;

  /// What has been done so far.
  final List<FcWorkEntry> entries;

  /// Remembers inside of a transcript whether the steps are open.
  final Object? id;

  @override
  Widget build(BuildContext context) => Foldable(
    id: id,
    header: (context, open, toggle) =>
        _Line(work: this, open: open, onTap: entries.isEmpty ? null : toggle),
    body: (context) => Padding(
      padding: const EdgeInsets.only(bottom: FcSpace.x2),
      child: WorkEntries(entries: entries),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line({required this.work, required this.open, required this.onTap});

  final FcLiveWork work;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final words = context.chatStrings;
    final hue = context.dependOnInheritedWidgetOfExactType<AgentTint>()?.hue;
    final quiet = fc.type.callout.copyWith(color: colors.textSecondary);
    // Next to large words there is no room for the time.
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final label = AnimatedSwitcher(
      duration: fc.motion.duration(FcMove.fade),
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          for (final child in previous)
            Positioned(left: 0, right: 0, child: child),
          ?current,
        ],
      ),
      child: WholeWords(
        work.label,
        key: ValueKey(work.label),
        maxLines: large ? 4 : 2,
        style: fc.type.callout.copyWith(color: colors.text),
      ),
    );
    final rest = [
      if (work.startedAt case final start?)
        TimeText(since: start, prefix: large ? '' : ' · ', style: quiet),
      if (onTap != null) FoldArrow(open: open),
    ];
    final text = large
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label,
              if (rest.isNotEmpty) Row(children: rest),
            ],
          )
        : Row(
            children: [
              Flexible(child: label),
              ...rest,
            ],
          );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: fc.target),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: Semantics(
                container: true,
                button: onTap != null ? true : null,
                expanded: onTap == null ? null : open,
                onTap: onTap,
                onTapHint: onTap == null
                    ? null
                    : open
                    ? context.strings.collapse
                    : context.strings.expand,
                child: TappableSurface(
                  color: colors.page.withValues(alpha: 0),
                  radius: FcSpace.x2,
                  onTap: onTap,
                  // The finger may also miss the words by a little.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: fc.target),
                    child: Row(
                      children: [
                        AgentOrb(
                          hue: hue ?? AgentHue.wing,
                          size: symbolSize(context, 22),
                          state: OrbState.working,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: work.place == null
                                ? text
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      text,
                                      WholeWords(
                                        work.place!,
                                        style: fc.type.footnote.copyWith(
                                          color: colors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (work.onStop != null)
            Transform.translate(
              // The circle ends where the text column ends.
              offset: Offset(
                Directionality.of(context) == TextDirection.ltr
                    ? FcSpace.x2
                    : -FcSpace.x2,
                0,
              ),
              child: FcIconButton(
                icon: FcIcon.stop,
                label: words.stop,
                kind: FcButtonKind.secondary,
                size: FcButtonSize.small,
                tint: quietTint(colors),
                onPressed: work.onStop,
              ),
            ),
        ],
      ),
    );
  }
}
