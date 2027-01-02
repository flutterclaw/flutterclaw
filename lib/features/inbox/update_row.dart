import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/look/node_offers.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/moved_in.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../accounts/account_facts.dart';
import '../accounts/health_words.dart';
import '../channels/channel_refusal.dart';
import '../chats/chat_deeds.dart';
import '../chats/chat_row.dart';
import 'need_row.dart';
import 'updates.dart';

/// News in one or two lines. A tap leads to the place where more is said or
/// where it can be repaired.
class UpdateRow extends ConsumerWidget {
  const UpdateRow(
    this.update, {
    required this.isNew,
    required this.onClear,
    this.isLast = false,
    super.key,
  });

  final Update update;

  /// The user has not seen it before.
  final bool isNew;
  final VoidCallback onClear;
  final bool isLast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final clear = FcAction(
      label: words.inboxClearOne,
      icon: FcIcon.close,
      onSelected: onClear,
    );
    Widget row({
      required Widget leading,
      required String title,
      required VoidCallback onTap,
      String? text,
      FcTone? tone,
    }) => FcPlainRow(
      leading: leading,
      title: title,
      maxTitleLines: 2,
      subtitle: text,
      // Our own sentences say what to do and are never cut. Of what a routine wrote
      // the beginning is enough.
      maxSubtitleLines: update is RoutineUpdate ? 2 : 6,
      subtitleTone: tone,
      meta: switch (update.at) {
        final at? => When.of(context).inList(at),
        null => null,
      },
      unread: isNew,
      badgeLabel: isNew ? words.inboxNew : null,
      menu: [clear],
      last: isLast,
      onTap: onTap,
    );
    return FcSwipe(
      trailing: [clear],
      child: switch (update) {
        final RoutineUpdate update => _RoutineResult(update, row: row),
        final MachineUpdate update => row(
          leading: NeedSign(update.machine.kind.icon, tone: FcTone.danger),
          title: update.isSignedOut
              ? words.inboxSignedOut(update.machine.nameIn(context))
              : words.inboxBlocked(update.machine.nameIn(context)),
          text: update.isSignedOut
              ? words.inboxSignedOutText
              : words.trouble(update.trouble),
          onTap: () => context.cover(
            update.isSignedOut
                ? SignInAgainCover(update.machine.id)
                : SettingsCover([MachineSpot(update.machine.id)]),
          ),
        ),
        LendingUpdate(:final machine, :final trouble) => row(
          leading: NeedSign(machine.kind.icon),
          title: words.inboxLending(machine.nameIn(context)),
          text: switch (trouble) {
            Trouble(kind: TroubleKind.waitingForApproval) =>
              words.inboxLendingWaits,
            Trouble(missing: _?) => words.inboxLendingPlugin,
            _ => words.trouble(trouble),
          },
          onTap: () => context.cover(SettingsCover([MachineSpot(machine.id)])),
        ),
        AccountUpdate(:final account, :final health) => row(
          leading: Mark.provider(
            account.id,
            name: account.name,
            size: ChatFace.size,
          ),
          title: health == AccountHealth.keyRefused
              ? words.inboxKeyRefused(account.name)
              : words.accountProblem(account, health).$1,
          text: words.inboxAccountText,
          onTap: () => context.cover(SettingsCover([AccountSpot(account.id)])),
        ),
        ChatUpdate(:final chat) => _chat(context, ref, chat, row),
        ChannelUpdate(:final channel) => row(
          leading: Mark.channel(
            channel.id,
            name: channel.name,
            size: ChatFace.size,
          ),
          title: words.inboxChannel(channel.name),
          text: words.channelAttention(channel),
          onTap: () => context.cover(SettingsCover([ChannelSpot(channel.id)])),
        ),
        HelperUpdate(:final helper) => row(
          leading: const NeedSign(FcIcon.connection, tone: FcTone.neutral),
          title: words.inboxHelper(words.revealed(helper.name)),
          text: words.row(offersOf(words, helper.commands)),
          onTap: () => context.cover(const SettingsCover([ConnectionsSpot()])),
        ),
        OldWhatsAppUpdate(:final number) => row(
          leading: const NeedSign(FcIcon.message, tone: FcTone.neutral),
          title: words.inboxOldWhatsapp,
          text: words.inboxOldWhatsappText('+$number'),
          onTap: () =>
              context.cover(const SettingsCover([ChannelSpot('whatsapp')])),
        ),
        VoiceNoteUpdate() => row(
          leading: const NeedSign(FcIcon.mic, tone: FcTone.neutral),
          title: words.inboxVoiceNote,
          text: words.inboxVoiceNoteText,
          onTap: () => context.cover(const SettingsCover([AccountsSpot()])),
        ),
        MoreMovedUpdate(:final report) => row(
          leading: const NeedSign(FcIcon.history, tone: FcTone.neutral),
          title: words.inboxMoreMoved,
          text: movedInShort(context, ref, report),
          onTap: () => unawaited(
            showMovedIn(context, report, title: words.inboxMoreMoved),
          ),
        ),
        OldVersionUpdate() => row(
          leading: const NeedSign(FcIcon.storage, tone: FcTone.neutral),
          title: words.inboxOldVersion,
          text: words.inboxOldVersionText,
          onTap: () => context.cover(const SettingsCover([StorageSpot()])),
        ),
      },
    );
  }
}

Widget _chat(BuildContext context, WidgetRef ref, ChatSummary chat, _Row row) {
  final machine = ref.watch(fleetProvider).find(chat.ref.machineId);
  if (machine == null) return const SizedBox.shrink();
  final agent = agentOf(context, machine, chat.ref.agentId);
  return row(
    leading: ChatFace(chat, agent: agent),
    title: chatTitle(context.words, chat),
    text: context.words.inboxChatFailed(agent.name),
    tone: FcTone.danger,
    onTap: () => context.open(ChatSpot(chat.ref)),
  );
}

typedef _Row = Widget Function({
  required Widget leading,
  required String title,
  required VoidCallback onTap,
  String? text,
  FcTone? tone,
});

/// What a routine brought. Its words are fetched when the row comes into view.
class _RoutineResult extends ConsumerStatefulWidget {
  const _RoutineResult(this.update, {required this.row});

  final RoutineUpdate update;
  final _Row row;

  @override
  ConsumerState<_RoutineResult> createState() => _RoutineResultState();
}

class _RoutineResultState extends ConsumerState<_RoutineResult> {
  RoutineRun? _run;

  /// Whether the machine was connected when it was asked last.
  bool _wasUp = false;

  Routine get _routine => widget.update.routine;

  Future<void> _load(Machine machine) async {
    try {
      final runs = await machine.routines?.runs(_routine, limit: 1);
      if (mounted) setState(() => _run = runs?.firstOrNull);
    } on Exception catch (error, trace) {
      // The row says enough without it, and the page of the routine tells why.
      troubleOf(error, trace);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final routine = _routine;
    final machine = ref.watch(fleetProvider).find(routine.machineId);
    if (machine == null) return const SizedBox.shrink();
    final isUp = machine.link.watch(context).isUp;
    if (_run == null && isUp && !_wasUp) unawaited(_load(machine));
    _wasUp = isUp;
    final RoutineUpdate(:hasFailed, :isNotSent) = widget.update;
    final chat = _run?.chat;
    return widget.row(
      leading: OrbOf(
        agentOf(context, machine, routine.agentId),
        isLabeled: true,
      ),
      title: hasFailed ? words.inboxRoutineFailed(routine.name) : routine.name,
      text: hasFailed
          ? plainLine(
                  readableError(_run?.error) ??
                      readableError(routine.lastError),
                ) ??
                words.inboxRoutineFailedText
          : isNotSent
          ? words.routinesLastNotSent
          : plainLine(_run?.summary) ?? words.inboxRoutineOk,
      tone: hasFailed || isNotSent ? FcTone.danger : null,
      onTap: () => context.open(
        // Its page can send it again.
        chat == null || isNotSent
            ? RoutineSpot(routine.machineId, routine.id)
            : ChatSpot(chat),
      ),
    );
  }
}
