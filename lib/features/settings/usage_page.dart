import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'usage_chart.dart';
import 'usage_summary.dart';

/// What the agents of this phone have consumed.
class UsagePage extends ConsumerStatefulWidget {
  const UsagePage({super.key});

  @override
  ConsumerState<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends ConsumerState<UsagePage> {
  int _days = UsageSummary.usualDays;
  int? _picked;

  Future<UsageSummary> _load() async {
    final now = ref.read(nowProvider)();
    final count = _days;
    final rows = await ref
        .read(thisPhoneProvider)
        .storage
        .usage(since: UsageSummary.firstDay(now, count));
    return UsageSummary.of(rows, now, count);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    return FcPage(
      title: words.settingsUsage,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
            child: FcChoice<int>(
              label: words.settingsUsageRange,
              options: {
                7: words.settingsUsageWeek,
                30: words.settingsUsageMonth,
              },
              value: _days,
              onChanged: (days) => setState(() {
                _days = days;
                _picked = null;
              }),
            ),
          ),
        ),
        Loaded.sliver(
          load: _load,
          about: _days,
          builder: (context, summary, _) => summary.isEmpty
              ? SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: FcEmpty(
                      icon: FcIcon.usage,
                      title: words.settingsUsageEmpty,
                      text: words.settingsUsageEmptyText,
                    ),
                  ),
                )
              : _Figures(
                  summary: summary,
                  picked: _picked != null && _picked! < summary.days.length
                      ? _picked
                      : null,
                  onPicked: (day) => setState(() => _picked = day),
                ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _Figures extends ConsumerWidget {
  const _Figures({
    required this.summary,
    required this.picked,
    required this.onPicked,
  });

  final UsageSummary summary;
  final int? picked;
  final ValueChanged<int?> onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final when = When.of(context);
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final hasOthers = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .any((machine) => machine.kind != MachineKind.phone);
    String dayWords(int index) {
      final day = summary.days[index];
      final tokens = words.tokens(day.tokens);
      return day.cost > 0
          ? words.settingsUsageDayCost(
              when.date(day.day),
              tokens,
              words.dollars(day.cost),
            )
          : words.settingsUsageDay(when.date(day.day), tokens);
    }

    final count = summary.days.length;
    final highest = summary.days.fold(
      0,
      (max, day) => day.tokens > max ? day.tokens : max,
    );
    final secondary = context.type.callout.copyWith(
      color: context.colors.textSecondary,
    );
    final hasCost = summary.cost > 0;
    final shown = picked == null ? null : summary.days[picked!];
    final cost = shown?.cost ?? summary.cost;
    final tokens = words.tokens(shown?.tokens ?? summary.tokens);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: FcSection(
            footer: [
              if (hasOthers) words.settingsUsageHere,
              if (hasCost) words.settingsUsageEstimate,
              if (summary.hasUnpriced) words.settingsUsageUnpriced,
            ].join('\n').nullIfEmpty,
            children: [
              FcRowSurface(
                padding: const EdgeInsets.all(FcSpace.x4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: FcSpace.x4,
                  children: [
                    Semantics(
                      header: true,
                      child: MergeSemantics(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            WholeWords(
                              cost > 0 ? words.dollars(cost) : tokens,
                              style: context.type.largeTitle,
                            ),
                            WholeWords(
                              shown == null
                                  ? words.settingsUsageTokens(tokens, count)
                                  : words.settingsUsageDay(
                                      when.date(shown.day),
                                      tokens,
                                    ),
                              style: secondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    UsageChart(
                      values: [for (final day in summary.days) day.tokens],
                      label: words.settingsUsageChart,
                      valueLabel: dayWords,
                      scaleLabel: words.tokens(highest),
                      startLabel: when.date(summary.days.first.day),
                      endLabel: when.date(summary.days.last.day),
                      selected: picked,
                      onSelected: onPicked,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _shares(context, words.settingsUsageByAgent, summary.byAgent, (id) {
          final agent = agents.where((agent) => agent.id == id).firstOrNull;
          return agent?.name ?? words.settingsUsageDeletedAgent;
        }),
        _shares(
          context,
          words.settingsUsageByModel,
          summary.byModel,
          (id) => id,
        ),
      ],
    );
  }

  Widget _shares(
    BuildContext context,
    String header,
    List<ShareUsage> shares,
    String Function(String id) name,
  ) {
    final words = context.words;
    return FcSliverSection(
      header: header,
      itemCount: shares.length,
      itemBuilder: (context, index) {
        final share = shares[index];
        return _Share(
          title: name(share.id),
          tokens: words.tokens(share.tokens),
          cost: share.cost > 0 ? words.dollars(share.cost) : null,
          // One share is the whole, and a full bar says nothing.
          part: shares.length > 1 ? share.tokens / summary.tokens : null,
        );
      },
    );
  }
}

/// Who took how much of the whole.
class _Share extends StatelessWidget {
  const _Share({
    required this.title,
    required this.tokens,
    required this.cost,
    required this.part,
  });

  final String title;
  final String tokens;
  final String? cost;
  final double? part;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final quiet = context.type.footnote.copyWith(color: colors.textSecondary);
    return FcRowSurface(
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // Without the bar between them the lines belong together.
          spacing: part == null ? 0 : FcSpace.x2,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: FcSpace.x3,
              children: [
                WholeWords(title, style: context.type.body),
                WholeWords(cost ?? tokens, style: context.type.body),
              ],
            ),
            if (part case final part?)
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(FcSpace.x1),
                  child: SizedBox(
                    height: FcSpace.x1 + FcSpace.x1 / 2,
                    child: ColoredBox(
                      color: colors.fill,
                      child: FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: part.clamp(0.01, 1.0),
                        child: ColoredBox(color: colors.accent),
                      ),
                    ),
                  ),
                ),
              ),
            if (cost != null) WholeWords(tokens, style: quiet),
          ],
        ),
      ),
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}
