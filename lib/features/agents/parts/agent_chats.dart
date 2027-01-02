import 'dart:async';
import 'dart:math' as math;

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import 'known_agent.dart';

/// The latest chats of an agent, and the others on demand. A sliver that takes no
/// room when there are none.
class AgentChats extends StatefulWidget {
  const AgentChats({required this.agent, required this.feed, super.key});

  final KnownAgent agent;

  /// Belongs to the page.
  final ChatFeed feed;

  @override
  State<AgentChats> createState() => _AgentChatsState();
}

class _AgentChatsState extends State<AgentChats> {
  static const int _atFirst = 3;
  static const int _more = 20;

  int _shown = _atFirst;

  void _showMore() {
    setState(() => _shown += _more);
    final state = widget.feed.state.value;
    if (state.hasMore && state.chats.length < _shown) {
      unawaited(widget.feed.loadMore());
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final state = widget.feed.state.watch(context);
    final count = math.min(state.chats.length, _shown);
    if (count == 0) return const SliverToBoxAdapter();
    final hasMore = state.hasMore || state.chats.length > count;
    return FcSliverSection(
      header: words.appChats,
      itemCount: count + (hasMore ? 1 : 0),
      itemBuilder: (context, index) => index == count
          ? FcButtonRow(
              label: words.agentsMoreChats,
              busy: state.isLoading,
              onPressed: _showMore,
            )
          : _ChatRow(state.chats[index]),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow(this.chat);

  final ChatSummary chat;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcRow(
      title: chat.title ?? chat.preview ?? words.agentsChatUntitled,
      maxTitleLines: 2,
      subtitle: switch (chat) {
        ChatSummary(needsAnswer: true) => words.agentsWaiting,
        ChatSummary(isRunning: true) => words.agentsWorking,
        _ => null,
      },
      subtitleTone: chat.needsAnswer ? FcTone.needsYou : null,
      value: switch (chat.lastActiveAt) {
        final at? => When.of(context).inList(at),
        null => null,
      },
      onTap: () => context.open(ChatSpot(chat.ref)),
    );
  }
}

/// What an agent does by itself. A sliver that takes no room when that is
/// nothing.
class AgentRoutines extends StatefulWidget {
  const AgentRoutines(this.agent, {super.key});

  final KnownAgent agent;

  @override
  State<AgentRoutines> createState() => _AgentRoutinesState();
}

class _AgentRoutinesState extends State<AgentRoutines> {
  static const int _atFirst = 3;

  bool _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final KnownAgent(:machine, :machineId, :id) = widget.agent;
    final routines = [
      for (final routine
          in machine.routines?.all.watch(context) ?? const <Routine>[])
        if (routine.agentId == id && !routine.isDone) routine,
    ]..sort(_byUrgency);
    if (routines.isEmpty) return const SliverToBoxAdapter();
    // A button for a single hidden one would take as much room as the routine.
    final isShort = !_showsAll && routines.length > _atFirst + 1;
    final count = isShort ? _atFirst : routines.length;
    return FcSliverSection(
      header: words.appRoutines,
      itemCount: count + (isShort ? 1 : 0),
      itemBuilder: (context, index) => index == count
          ? FcButtonRow(
              label: words.agentsMoreChats,
              onPressed: () => setState(() => _showsAll = true),
            )
          : _RoutineRow(machineId, routines[index]),
    );
  }
}

/// What went wrong first, then what comes next, and last what does not run by
/// itself: only the first of them are shown.
int _byUrgency(Routine a, Routine b) {
  int rank(Routine routine) => switch (routine) {
    _ when _hasFailed(routine) => 0,
    Routine(isEnabled: true, nextRunAt: _?) => 1,
    Routine(isEnabled: true) => 2,
    _ => 3,
  };
  final order = rank(a).compareTo(rank(b));
  if (order != 0) return order;
  final (first, second) = (a.nextRunAt, b.nextRunAt);
  final time = first == null || second == null ? 0 : first.compareTo(second);
  return time != 0 ? time : a.name.compareTo(b.name);
}

bool _hasFailed(Routine routine) =>
    routine.isEnabled &&
    (routine.lastResult == RoutineResult.failed ||
        routine.lastResult == RoutineResult.notSent);

class _RoutineRow extends StatelessWidget {
  const _RoutineRow(this.machineId, this.routine);

  final String machineId;
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final hasFailed = _hasFailed(routine);
    return FcRow(
      title: routine.name,
      maxTitleLines: 2,
      subtitle: switch (routine) {
        Routine(isEnabled: false) => words.agentsRoutinePaused,
        _ when hasFailed =>
          routine.lastResult == RoutineResult.notSent
              ? words.routinesLastNotSent
              : words.agentsRoutineFailed,
        Routine(:final nextRunAt?) => When.of(context).full(nextRunAt),
        _ => null,
      },
      subtitleTone: hasFailed ? FcTone.danger : null,
      onTap: () => context.open(RoutineSpot(machineId, routine.id)),
    );
  }
}
