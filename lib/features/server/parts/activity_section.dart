import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/agent_look.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../chats/chat_deeds.dart' show chatTitle;
import '../../chats/chat_row.dart' show ChatFace;
import '../../routines/facts.dart';
import '../../settings/usage_summary.dart';

/// The chats of [machine] in which something happened, also what nobody had
/// asked for at that moment. The work of helpers belongs to a chat that is there
/// itself.
ChatFeed recentChats(Machine machine) => machine.chats(
  ChatFilter(origins: {...ChatOrigin.values}..remove(ChatOrigin.helper)),
);

/// What the agents of [machine] did last, what they do next, and what they used
/// today.
class ServerActivity extends ConsumerStatefulWidget {
  const ServerActivity(this.machine, {super.key});

  final Machine machine;

  @override
  ConsumerState<ServerActivity> createState() => _ServerActivityState();
}

class _ServerActivityState extends ConsumerState<ServerActivity> {
  static const int _most = 3;

  late final ChatFeed _chats = recentChats(widget.machine);

  @override
  void dispose() {
    _chats.close();
    super.dispose();
  }

  /// The next routine that runs by itself.
  Routine? _next(BuildContext context) {
    Routine? next;
    for (final routine
        in widget.machine.routines?.all.watch(context) ?? const <Routine>[]) {
      final at = routine.nextRunAt;
      if (at == null || !routine.isEnabled || routine.isDone) continue;
      if (next == null || at.isBefore(next.nextRunAt!)) next = routine;
    }
    return next;
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final feed = _chats.state.watch(context);
    // Pinned ones come first in a feed, and are not the last ones.
    final chats = [
      for (final chat in feed.chats)
        if (chat.lastActiveAt != null) chat,
    ]..sort((a, b) => b.lastActiveAt!.compareTo(a.lastActiveAt!));
    final next = _next(context);
    return FcSection(
      header: words.serverActivity,
      children: [
        if (chats.isEmpty && !feed.isLoading)
          FcRow(
            icon: FcIcon.chats,
            title: words.serverActivityNone,
            subtitle: words.serverActivityNoneWhy,
          ),
        for (final chat in chats.take(_most))
          _Chat(chat, widget.machine, key: ValueKey(chat.ref)),
        if (next != null) _NextRoutine(next),
        _Today(latest: chats.firstOrNull?.lastActiveAt),
      ],
    );
  }
}

class _Chat extends StatelessWidget {
  const _Chat(this.chat, this.machine, {super.key});

  final ChatSummary chat;
  final Machine machine;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final agent = agentOf(context, machine, chat.ref.agentId);
    final spot = ChatSpot(chat.ref);
    return FcRow(
      leading: ChatFace(chat, agent: agent, ground: context.colors.card),
      title: chatTitle(words, chat),
      subtitle: chat.isRunning
          ? words.appWorking(agent.name)
          : words.serverFacts(
              agent.name,
              When.of(context).inList(chat.lastActiveAt!),
            ),
      maxTitleLines: 1,
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}

class _NextRoutine extends ConsumerWidget {
  const _NextRoutine(this.routine);

  final Routine routine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final spot = RoutineSpot(routine.machineId, routine.id);
    return FcRow(
      icon: FcIcon.routines,
      iconTone: FcTone.info,
      title: words.serverNext(routine.name),
      subtitle: routineFacts(
        words,
        When.of(context),
        routine,
        ref.watch(nowProvider)(),
      ),
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}

class _Today extends ConsumerStatefulWidget {
  const _Today({required this.latest});

  /// When an agent was last at work. What it used is known then.
  final DateTime? latest;

  @override
  ConsumerState<_Today> createState() => _TodayState();
}

class _TodayState extends ConsumerState<_Today> {
  UsageSummary? _today;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_Today oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.latest != widget.latest) unawaited(_load());
  }

  Future<void> _load() async {
    final now = ref.read(nowProvider)();
    final storage = ref.read(thisPhoneProvider).storage;
    try {
      final rows = await storage.usage(since: UsageSummary.firstDay(now, 1));
      if (mounted) setState(() => _today = UsageSummary.of(rows, now, 1));
    } on Trouble {
      // Its page says why. What was known here stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final today = _today;
    return FcRow(
      icon: FcIcon.usage,
      iconTone: FcTone.info,
      title: words.serverToday,
      subtitle: switch (today) {
        null => null,
        UsageSummary(isEmpty: true) => words.serverTodayNone,
        UsageSummary(:final tokens, cost: 0) => words.tokens(tokens),
        UsageSummary(:final tokens, :final cost) => words.serverFacts(
          words.tokens(tokens),
          words.dollars(cost),
        ),
      },
      selected: context.showsBeside(const UsageSpot()),
      onTap: () => context.open(const UsageSpot()),
    );
  }
}
