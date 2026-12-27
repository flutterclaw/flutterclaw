import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'borrowers.dart';
import 'history_feed.dart';
import 'history_row.dart';

/// When agents used the phone, and for what.
class LendingHistoryPage extends ConsumerStatefulWidget {
  const LendingHistoryPage({super.key});

  @override
  ConsumerState<LendingHistoryPage> createState() => _LendingHistoryPageState();
}

class _LendingHistoryPageState extends ConsumerState<LendingHistoryPage> {
  late final HistoryFeed _feed = HistoryFeed(ref.read(lendingProvider).history);

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  Future<void> _clear() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.lendingHistoryClearTitle,
      message: words.lendingHistoryClearText,
      confirm: words.lendingHistoryClearConfirm,
      destructive: true,
    );
    if (sure && mounted) await attempt(context, _feed.clear);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return ListenableBuilder(
      listenable: _feed,
      builder: (context, _) {
        final entries = _feed.entries;
        final isEmpty = entries?.isEmpty ?? false;
        return FcPage(
          title: words.lendingHistory,
          grouped: true,
          items: [
            FcBarItem(
              id: 'clear',
              label: words.lendingHistoryClear,
              icon: FcIcon.delete,
              showLabel: true,
              onPressed: isEmpty || entries == null
                  ? null
                  : () => unawaited(_clear()),
            ),
          ],
          slivers: [
            SliverToBoxAdapter(child: _filter(context)),
            if (entries == null)
              switch (_feed.trouble) {
                final trouble? => SliverFillRemaining(
                  hasScrollBody: false,
                  child: TroubleView(trouble, onRetry: _feed.load),
                ),
                null => const SliverToBoxAdapter(child: FcSkeleton.rows(6)),
              }
            else if (isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: FcEmpty(
                    icon: FcIcon.history,
                    title: words.lendingHistoryEmpty,
                    text: words.lendingHistoryEmptyText,
                  ),
                ),
              )
            else ...[
              ..._days(context, entries),
              if (_feed.hasMore || _feed.trouble != null)
                SliverToBoxAdapter(
                  child: FcSection(
                    footer: switch (_feed.trouble) {
                      final trouble? => words.trouble(trouble),
                      null => null,
                    },
                    children: [
                      FcButtonRow(
                        label: words.lendingHistoryEarlier,
                        busy: _feed.isReading,
                        onPressed: () => unawaited(_feed.more()),
                      ),
                    ],
                  ),
                ),
            ],
            const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
          ],
        );
      },
    );
  }

  /// One group for each day, the newest first.
  List<Widget> _days(BuildContext context, List<LendingEntry> entries) {
    final when = When.of(context);
    final days = <DateTime, List<LendingEntry>>{};
    for (final entry in entries) {
      final at = entry.at.toLocal();
      (days[DateTime(at.year, at.month, at.day)] ??= []).add(entry);
    }
    return [
      for (final MapEntry(key: day, value: ofDay) in days.entries)
        FcSliverSection(
          header: when.day(day),
          itemCount: ofDay.length,
          itemBuilder: (context, index) => HistoryRow(ofDay[index]),
        ),
    ];
  }

  /// Chips for the agents that could have done something.
  Widget _filter(BuildContext context) {
    final words = context.words;
    final book = ref.watch(lendingProvider).book;
    final chips = [
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        if (machine.kind != MachineKind.phone)
          if (!machine.tellsWhoAsks) ...[
            if (book.isLent(machine.id))
              _chip(
                Borrower(machine.id, null),
                label: machine.nameIn(context),
                picture: FcIconView(machine.kind.icon, size: FcSpace.x5),
              ),
          ] else
            for (final agent in machine.agents.all.watch(context))
              if (book.isLent(machine.id) ||
                  book.agentsOf(machine.id).contains(agent.id))
                _chip(
                  Borrower(machine.id, agent.id),
                  label: agent.name,
                  picture: OrbOf(agent, size: FcSpace.x5),
                ),
    ];
    if (chips.length < 2) return const SizedBox.shrink();
    final margin = FcWidth.of(context).margin;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x2, margin, 0),
      child: Row(
        spacing: FcSpace.x2,
        children: [
          FcChip(
            label: words.lendingHistoryAll,
            selected: _feed.only == null,
            onTap: () => unawaited(_feed.show(null)),
          ),
          ...chips,
        ],
      ),
    );
  }

  Widget _chip(
    Borrower borrower, {
    required String label,
    required Widget picture,
  }) => FcChip(
    label: label,
    leading: picture,
    selected: _feed.only == borrower,
    onTap: () => unawaited(_feed.show(borrower)),
  );
}
