import 'dart:async';

import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/abilities.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/lend_card.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'history_feed.dart';

/// One thing an agent did with this phone, or tried to do.
class HistoryRow extends ConsumerWidget {
  const HistoryRow(this.entry, {this.showsWho = true, super.key});

  final LendingEntry entry;

  /// Left out on the page of one agent.
  final bool showsWho;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final when = When.of(context);
    final at = entry.at.toLocal();
    final time = when.time(at);
    final line = showsWho
        ? words.lendingHistoryLine(
            borrowerName(context, ref, entry.request.borrower),
            time,
          )
        : words.lendingHistoryLine(when.day(at), time);
    final problem = entry.problem;
    return FcRow(
      icon: entry.request.action.deed.icon,
      // The details are what the agent wrote, so nothing in them may hide.
      title: revealed(lentWhat(context, entry.request)),
      maxTitleLines: 3,
      subtitle: problem == null || problem.isEmpty
          ? line
          : words.lendingHistoryProblem(line, revealed(problem)),
      maxSubtitleLines: 4,
      // What was done is the usual case and goes without saying.
      value: switch (entry.outcome) {
        LendingOutcome.done => null,
        LendingOutcome.refused => words.lendingHistoryRefused,
        LendingOutcome.unanswered => words.lendingHistoryUnanswered,
        LendingOutcome.failed => words.lendingHistoryFailed,
      },
    );
  }
}

/// The latest few things done in the name of [borrower].
class RecentHistory extends StatefulWidget {
  const RecentHistory({
    required this.borrower,
    required this.history,
    super.key,
  });

  final Borrower borrower;
  final LendingHistory history;

  @override
  State<RecentHistory> createState() => _RecentHistoryState();
}

class _RecentHistoryState extends State<RecentHistory> {
  static const int _count = 4;

  late final HistoryFeed _feed = HistoryFeed(
    widget.history,
    only: widget.borrower,
    page: _count,
  );

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _feed,
    builder: (context, _) {
      final words = context.words;
      final entries = _feed.entries;
      final trouble = _feed.trouble;
      if (entries == null && trouble == null) return const SizedBox.shrink();
      return FcSection(
        header: words.lendingDid,
        children: [
          if (entries == null) ...[
            FcRow(title: words.trouble(trouble!)),
            FcButtonRow(
              label: words.appTryAgain,
              onPressed: () => unawaited(_feed.load()),
            ),
          ] else if (entries.isEmpty)
            FcRow(title: words.lendingDidNothing)
          else ...[
            for (final entry in entries.take(_count))
              HistoryRow(entry, showsWho: false),
            FcButtonRow(
              label: words.lendingShowAll,
              onPressed: () => context.open(const LendingHistorySpot()),
            ),
          ],
        ],
      );
    },
  );
}
