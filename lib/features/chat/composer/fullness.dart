import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../chat_acts.dart';
import '../details/room.dart';

/// Below this nobody has to think about it.
const double _worthSaying = 0.6;

/// The ring at the composer that says how near the next summary is. Null as
/// long as there is a lot of room.
FcComposerGauge? fullnessOf(
  BuildContext context,
  ChatActs acts,
  ChatDetails details,
) {
  final fullness = details.fullness;
  if (fullness == null || fullness < _worthSaying) return null;
  final words = context.words;
  final isHigh = fullness >= Room.high;
  return FcComposerGauge(
    value: fullness,
    isHigh: isHigh,
    label: isHigh ? words.chatRoomSoon : words.chatRoomLong,
    onTap: () => unawaited(_showRoom(context, acts)),
  );
}

Future<void> _showRoom(BuildContext context, ChatActs acts) => showFcSheet(
  context,
  title: context.words.chatMemory,
  builder: (_) =>
      SingleChildScrollView(child: SafeArea(top: false, child: _RoomNow(acts))),
);

class _RoomNow extends StatelessWidget {
  const _RoomNow(this.acts);

  final ChatActs acts;

  @override
  Widget build(BuildContext context) {
    final details = acts.handle.details.watch(context);
    final canSummarize = acts.can(Ability.compact) && !details.isReadOnly;
    return ValueListenableBuilder(
      valueListenable: acts.busy,
      builder: (context, busy, _) => Room(
        details,
        hasTitle: false,
        isBusy: busy.contains(ChatActs.compacting),
        onSummarize: canSummarize ? () => unawaited(_summarize(context)) : null,
      ),
    );
  }

  Future<void> _summarize(BuildContext context) async {
    final isDone = await acts.compact();
    if (isDone && context.mounted) Navigator.pop(context);
  }
}
