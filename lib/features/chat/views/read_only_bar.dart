import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../chat_acts.dart';
import '../chat_facts.dart';
import 'origin_words.dart';

/// In place of the message field where the user can only read: where the chat is
/// answered, and how to go on here.
class ReadOnlyBar extends ConsumerWidget {
  const ReadOnlyBar({required this.acts, super.key});

  final ChatActs acts;

  /// Whether another chat can begin at [item]: at what was said, and not at a
  /// note between.
  static bool _isMessage(TimelineItem item) => switch (item) {
    UserMessage() => true,
    AgentReply(:final isLive) => !isLive,
    _ => false,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final chat = acts.handle.details.watch(context).ref;
    final summary = chat == null
        ? null
        : ref.watch(chatSummaryProvider(chat)).watch(context);
    final items = acts.handle.timeline.watch(context).items;
    final origin =
        summary?.channel ??
        items.reversed.whereType<UserMessage>().firstOrNull?.origin;
    final last = items.reversed.where(_isMessage).firstOrNull;
    final canGoOn =
        last != null && acts.machine.info.watch(context).can(Ability.branch);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x4,
        vertical: FcSpace.x2,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            switch ((origin, summary?.origin)) {
              (_, ChatOrigin.routine) => words.chatReadOnlyRoutine,
              (final origin?, _) => words.chatReadOnly(originName(origin)),
              _ => words.chatReadOnlyPlain,
            },
            textAlign: TextAlign.center,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
          if (canGoOn)
            FcButton(
              label: words.chatContinueHere,
              kind: FcButtonKind.plain,
              onPressed: () => acts.branch(last.id),
            ),
        ],
      ),
    );
  }
}
