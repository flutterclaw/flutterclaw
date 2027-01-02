import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/plain_list.dart';
import '../../app/services/app_services.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../chats/chat_deeds.dart';
import '../chats/older_chats.dart';
import 'hit_row.dart';
import 'matching.dart';
import 'result_news.dart';
import 'search_desk.dart';
import 'settings_index.dart';

/// Everything that was found, by kind. What this phone knows is there with the
/// first letter; the chats follow. A sliver.
class FoundView extends ConsumerWidget {
  const FoundView(
    this.words, {
    required this.query,
    required this.desk,
    required this.onOpen,
    required this.onOpenSettings,
    super.key,
  });

  final SearchWords words;
  final String query;
  final SearchDesk desk;
  final void Function(Destination destination, Spot spot) onOpen;
  final ValueChanged<Spot> onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = context.words;
    final machines = ref.watch(fleetProvider).machines.watch(context);
    final isOne = machines.length < 2;
    String? where(Machine machine) => isOne || machine.kind == MachineKind.phone
        ? null
        : machine.nameIn(context);
    String? place(Machine machine, String? what) =>
        switch ((where(machine), what)) {
          (final name?, final what?) => texts.searchPlace(name, what),
          (final name, final what) => name ?? what,
        };

    final agents = [
      for (final machine in machines)
        for (final agent in machine.agents.all.watch(context))
          if (words.isIn([agent.name, agent.description])) (machine, agent),
    ];
    final routines = [
      for (final machine in machines)
        for (final routine
            in machine.routines?.all.watch(context) ?? const <Routine>[])
          if (words.isIn([routine.name, routine.prompt])) (machine, routine),
    ];
    final isInChina = ref
        .watch(thisPhoneProvider)
        .accounts
        .isInMainlandChina
        .watch(context);
    final settings = findSettings(
      settingsIndex(
        texts,
        isAndroid: ref.watch(factsProvider).isAndroid,
        isInMainlandChina: isInChina,
      ),
      words,
    );
    final found = desk.found.watch(context);
    final isLooking = desk.isLooking.watch(context);
    final chats = found?.chats.state.watch(context);
    final archived = found?.archived.state.watch(context);
    final hasChats =
        (chats?.chats.isNotEmpty ?? false) ||
        (archived?.chats.isNotEmpty ?? false);
    final hasLocal =
        agents.isNotEmpty || routines.isNotEmpty || settings.isNotEmpty;
    final states = [?chats, ?archived];
    // Where hits are followed by more, the end of their list says it.
    final trouble = states
        .where((state) => state.chats.isEmpty || !state.hasMore)
        .map((state) => state.trouble)
        .nonNulls
        .firstOrNull;
    final isTryingAgain =
        trouble != null && states.any((state) => state.isLoading);
    final limits = _limits(context, ref, machines, states);
    void searchAgain() {
      unawaited(found?.chats.refresh());
      unawaited(found?.archived.refresh());
    }

    final count =
        agents.length +
        routines.length +
        settings.length +
        states.fold<int>(0, (sum, state) => sum + state.chats.length);
    final news = switch (count) {
      _ when isLooking || isTryingAgain => null,
      0 when trouble != null => null,
      0 => texts.searchNothing(query),
      _ when states.any((state) => state.hasMore || state.isCut) =>
        texts.searchCountMore(count),
      _ => texts.searchCount(count),
    };

    return FcSliverGroup(
      slivers: [
        SliverToBoxAdapter(child: ResultNews(news)),
        if (agents.isNotEmpty)
          _Group(
            header: texts.appAgents,
            count: agents.length,
            itemBuilder: (context, index) {
              final (machine, agent) = agents[index];
              return HitRow(
                words: words,
                leading: OrbOf(agent, size: HitRow.leadingSize),
                title: agent.name,
                subtitle: place(machine, agent.description),
                onTap: () =>
                    onOpen(Destination.agents, AgentSpot(machine.id, agent.id)),
              );
            },
          ),
        if (routines.isNotEmpty)
          _Group(
            header: texts.appRoutines,
            count: routines.length,
            itemBuilder: (context, index) {
              final (machine, routine) = routines[index];
              return HitRow(
                words: words,
                leading: const _Icon(FcIcon.routines),
                title: routine.name,
                subtitle: place(
                  machine,
                  // The task only says why it is here if the name does not.
                  words.isIn([routine.name])
                      ? agentOf(context, machine, routine.agentId).name
                      : routine.prompt,
                ),
                onTap: () => onOpen(
                  Destination.routines,
                  RoutineSpot(machine.id, routine.id),
                ),
              );
            },
          ),
        if (settings.isNotEmpty)
          _Group(
            header: texts.appSettings,
            count: settings.length,
            itemBuilder: (context, index) {
              final SettingsHit(:entry, :by) = settings[index];
              return HitRow(
                words: words,
                leading: _Icon(entry.icon),
                title: entry.title,
                subtitle: by == null ? entry.within : texts.searchSetting(by),
                onTap: () => onOpenSettings(entry.spot),
              );
            },
          ),
        if (found != null) ...[
          if (chats!.chats.isNotEmpty)
            _Chats(
              found.chats,
              state: chats,
              words: words,
              header: texts.appChats,
              where: where,
              onOpen: onOpen,
            ),
          if (archived!.chats.isNotEmpty)
            _Chats(
              found.archived,
              state: archived,
              words: words,
              header: texts.searchArchived,
              where: where,
              onOpen: onOpen,
            ),
        ],
        if ((isLooking || isTryingAgain) && !hasChats)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(FcSpace.x8),
              child: Center(child: FcSpinner(label: texts.searchLooking)),
            ),
          )
        else if (!hasChats && !hasLocal)
          SliverFillRemaining(
            hasScrollBody: false,
            // That nothing was found is only true if the search has worked.
            child: trouble != null
                ? TroubleView(trouble, onRetry: searchAgain)
                : FcEmpty(
                    icon: FcIcon.search,
                    title: texts.searchNothing(query),
                    text: [texts.searchNothingText, ?limits].join('\n\n'),
                  ),
          )
        else if (trouble != null && !isTryingAgain)
          SliverToBoxAdapter(
            child: ListEnd(
              texts.searchIncomplete,
              action: texts.appTryAgain,
              onPressed: searchAgain,
            ),
          ),
        if (limits != null && (hasChats || hasLocal))
          SliverToBoxAdapter(child: _Limits(limits)),
      ],
    );
  }
}

/// Hits of one kind. Many are folded, so that the chats below stay in sight.
class _Group extends StatefulWidget {
  const _Group({
    required this.header,
    required this.count,
    required this.itemBuilder,
  });

  static const int _few = 4;

  final String header;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    // One more row is not worth a button.
    final isFolded = !_isOpen && widget.count > _Group._few + 1;
    return FcSliverSection(
      header: widget.header,
      trailing: isFolded
          ? FcButton(
              label: context.words.searchMore,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              onPressed: () => setState(() => _isOpen = true),
            )
          : null,
      itemCount: isFolded ? _Group._few : widget.count,
      itemBuilder: widget.itemBuilder,
    );
  }
}

/// Chats that were found. The next ones are loaded when the end comes into view.
class _Chats extends ConsumerWidget {
  const _Chats(
    this.feed, {
    required this.state,
    required this.words,
    required this.header,
    required this.where,
    required this.onOpen,
  });

  final ChatFeed feed;
  final ChatFeedState state;
  final SearchWords words;
  final String header;
  final String? Function(Machine machine) where;
  final void Function(Destination destination, Spot spot) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = context.words;
    final fleet = ref.watch(fleetProvider);
    final chats = state.chats;
    return FcSliverSection(
      header: header,
      itemCount: chats.length + (state.hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == chats.length) {
          return FcRowSurface(
            padding: EdgeInsets.zero,
            child: OlderChats(feed, count: index),
          );
        }
        final chat = chats[index];
        final machine = fleet.find(chat.ref.machineId);
        // It was removed at this moment.
        if (machine == null) return const SizedBox.shrink();
        final agent = agentOf(context, machine, chat.ref.agentId);
        final spot = ChatSpot(chat.ref);
        final name = where(machine);
        final preview = chat.preview ?? agent.name;
        return HitRow(
          words: words,
          leading: OrbOf(agent, size: HitRow.leadingSize, isLabeled: true),
          title: chatTitle(texts, chat),
          subtitle: name == null ? preview : texts.searchPlace(name, preview),
          meta: switch (chat.lastActiveAt) {
            final at? => When.of(context).inList(at),
            null => null,
          },
          selected: context.showsBeside(spot),
          onTap: () => onOpen(Destination.chats, spot),
        );
      },
    );
  }
}

/// What the search does not reach, so that nobody takes "nothing found" for
/// "there is nothing". Null when it reaches everything.
String? _limits(
  BuildContext context,
  WidgetRef ref,
  List<Machine> machines,
  List<ChatFeedState> found,
) {
  final words = context.words;
  final gone = <String>[];
  final titlesOnly = <String>[];
  for (final machine in machines) {
    final name = machine.nameIn(context);
    if (ref.watch(linkMoodProvider(machine.id)).watch(context).isAway) {
      gone.add(name);
    } else {
      final info = machine.info.watch(context);
      if (!info.abilities.contains(Ability.search)) titlesOnly.add(name);
    }
  }
  // Many pages without a hit, and the rest was not looked at.
  final isCutShort = found.any(
    (state) => state.chats.isEmpty && state.hasMore && state.trouble == null,
  );
  final text = [
    if (gone.isNotEmpty) words.searchNotNow(words.row(gone)),
    if (titlesOnly.isNotEmpty) words.searchTitlesOnly(words.row(titlesOnly)),
    if (isCutShort) words.searchLatestOnly,
  ].join('\n');
  return text.isEmpty ? null : text;
}

class _Limits extends StatelessWidget {
  const _Limits(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: FcSpace.x8,
      vertical: FcSpace.x4,
    ),
    child: WholeWords(
      text,
      textAlign: TextAlign.center,
      style: context.type.footnote.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  );
}

class _Icon extends StatelessWidget {
  const _Icon(this.icon);

  final FcIcon icon;

  @override
  Widget build(BuildContext context) =>
      FcIconView(icon, size: FcSpace.x6, color: context.colors.textSecondary);
}
