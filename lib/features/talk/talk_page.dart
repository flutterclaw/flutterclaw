import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/ask_card.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'talk.dart';
import 'talk_words.dart';

/// A conversation by voice.
class TalkPage extends ConsumerStatefulWidget {
  const TalkPage({required this.chat, super.key});

  final ChatRef chat;

  @override
  ConsumerState<TalkPage> createState() => _TalkPageState();
}

class _TalkPageState extends ConsumerState<TalkPage> with Acting {
  late final AppLifecycleListener _life;
  late final StreamSubscription<Object?> _door;
  Machine? _machine;
  ChatHandle? _handle;
  Talk? _talk;

  bool _isHidden = false;
  bool _isCovered = false;
  bool _isTakingPicture = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onHide: () => _look(isHidden: true),
      onShow: () => _look(isHidden: false),
    );
    _door = ref.read(lockProvider).state.changes.listen((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covers = AppNavigator.watch(context).place.covers;
    _look(isCovered: covers.isEmpty || covers.last is! TalkCover);
    _begin();
  }

  /// The user has asked for somebody else, on the home screen for example.
  @override
  void didUpdateWidget(TalkPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chat == oldWidget.chat) return;
    _talk?.close();
    _talk = null;
    _begin();
    _look();
  }

  void _begin() {
    final chat = widget.chat;
    final machine = ref.read(fleetProvider).find(chat.machineId);
    if (machine == null) {
      // It was removed. Nobody hears what is said now.
      _talk?.close();
      return;
    }
    if (_talk != null) return;
    final words = context.words;
    _machine = machine;
    final handle = _handle = machine.openChat(chat.agentId, chat.chatId);
    _talk = Talk(
      speech: ref.read(speechProvider),
      chat: handle,
      words: talkWords(
        words,
        machine: machine.nameFor(words),
        isPhone: machine.kind == MachineKind.phone,
      ),
      canSteer: () => machine.info.value.can(Ability.steer),
    )..start();
  }

  @override
  void dispose() {
    _life.dispose();
    unawaited(_door.cancel());
    _talk?.close();
    super.dispose();
  }

  /// Nobody hears or speaks while the user does something else, or while somebody
  /// stands in front of the locked app.
  void _look({bool? isHidden, bool? isCovered, bool? isTakingPicture}) {
    _isHidden = isHidden ?? _isHidden;
    _isCovered = isCovered ?? _isCovered;
    _isTakingPicture = isTakingPicture ?? _isTakingPicture;
    final isLocked = !ref.read(lockProvider).isOpen;
    if (_isHidden || _isCovered || _isTakingPicture || isLocked) {
      _talk?.away();
    } else {
      _talk?.back();
    }
  }

  Future<void> _takePicture() async {
    _look(isTakingPicture: true);
    await act(() async {
      final file = await ref
          .read(outsideProvider)
          .takePicture(chat: _handle?.details.value.ref ?? widget.chat);
      if (file != null) _talk?.addFile(file);
    });
    if (mounted) _look(isTakingPicture: false);
  }

  /// Goes on in the chat itself.
  void _write() {
    final navigator = AppNavigator.of(context);
    final chat = _handle?.details.value.ref ?? widget.chat;
    // Before the chat is shown, which takes over what was not sent.
    _talk?.close();
    final under = navigator.place.trailOf(Destination.chats).lastOrNull;
    if (navigator.place.destination == Destination.chats &&
        (under == ChatSpot(chat) || under == ChatSpot(widget.chat))) {
      navigator.uncover();
    } else {
      navigator.go(Destination.chats, [ChatSpot(chat)]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final talk = _talk;
    final machine = _machine;
    final id = widget.chat.machineId;
    final isThere = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .any((machine) => machine.id == id);
    if (talk == null || machine == null || !isThere) {
      return const FcPage(
        title: '',
        child: TroubleView(Trouble(TroubleKind.notFound)),
      );
    }
    final words = context.words;
    final state = talk.state.watch(context);
    final agent = _handle!.details.watch(context).agent;
    final look = TalkLook.of(
      state,
      words,
      agent: agent.name,
      machine: machine.nameFor(words),
      isPhone: machine.kind == MachineKind.phone,
    );
    final phase = state.phase;
    final isBlocked = phase is Blocked;
    return FcBarePage(
      child: AgentTint(
        hue: hueOf(context, ref, machineId: id, agentId: widget.chat.agentId),
        child: FcVoiceView(
          state: look.state,
          status: look.status,
          note: look.hint,
          emoji: agent.emoji,
          level: switch (phase) {
            Hearing(:final level) => level,
            Speaking() => ref.watch(speechProvider).voiceLevel,
            _ => null,
          },
          captions: [
            for (final line in state.lines)
              FcCaption(line.text, isUser: line.isUser),
          ],
          muted: state.isMuted,
          onMute: isBlocked ? null : (muted) => talk.mute(isMuted: muted),
          onPicture:
              !isBlocked && machine.info.watch(context).can(Ability.attachments)
              ? _takePicture
              : null,
          pictureLabel: words.talkAddPicture,
          onKeyboard: _write,
          onInterrupt: switch (phase) {
            Starting() || Blocked() => null,
            Hearing() =>
              state.isMuted || state.lines.lastOrNull?.isUser == true
                  ? talk.tap
                  : null,
            Thinking() => state.ask == null ? talk.tap : null,
            // It must not look as if a tap were a yes.
            Resting(reason: TalkRest.question) => null,
            Speaking() || Resting() => talk.tap,
          },
          card: switch (phase) {
            Blocked(:final obstacle) => _WayOut(
              obstacle,
              onRetry: talk.tap,
              onWrite: _write,
            ),
            Resting(reason: TalkRest.question) => _Question(
              state.question ?? '',
              onAgree: talk.agree,
              onSkip: talk.tap,
            ),
            _ => switch (state.ask) {
              final item? => AskCard(item.ask, state: item.state),
              null => null,
            },
          },
          onEnd: context.leave,
        ),
      ),
    );
  }
}

/// What the machine wants to know before it takes the message.
class _Question extends StatelessWidget {
  const _Question(this.text, {required this.onAgree, required this.onSkip});

  final String text;
  final VoidCallback onAgree;

  /// The message stays in the chat, and the conversation goes on.
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) => FcFailure(
    title: context.words.talkNotSent,
    text: text.trim().isEmpty ? null : context.words.revealed(text),
    icon: FcIcon.question,
    tone: FcTone.needsYou,
    action: context.words.chatSendAnyway,
    onAction: onAgree,
    other: context.words.appCancel,
    onOther: onSkip,
  );
}

/// What can be done when the microphone cannot be used.
class _WayOut extends ConsumerWidget {
  const _WayOut(this.obstacle, {required this.onRetry, required this.onWrite});

  final SpeechObstacle obstacle;
  final VoidCallback onRetry;
  final VoidCallback onWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final (label, onPressed) = switch (obstacle) {
      SpeechObstacle.notAllowed => (
        words.talkOpenSettings,
        () => attempt(context, ref.read(outsideProvider).openSystemSettings),
      ),
      SpeechObstacle.busy ||
      SpeechObstacle.offline => (words.appTryAgain, onRetry),
      SpeechObstacle.unsupported => (words.talkWrite, onWrite),
    };
    return FcButton(
      label: label,
      size: FcButtonSize.large,
      onPressed: onPressed,
    );
  }
}
