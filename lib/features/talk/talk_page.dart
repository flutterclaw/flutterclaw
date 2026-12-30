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
import '../../app/services/own_recognition.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../settings/voice_preferences.dart';
import 'talk_desk.dart';
import 'talk_state.dart';
import 'talk_words.dart';

/// A conversation by voice, in large. Whoever leaves it goes on talking, see
/// `TalkFrame`; only *End* ends it.
class TalkPage extends ConsumerStatefulWidget {
  const TalkPage({required this.chat, super.key});

  final ChatRef chat;

  @override
  ConsumerState<TalkPage> createState() => _TalkPageState();
}

class _TalkPageState extends ConsumerState<TalkPage> with Acting {
  late final TalkDesk _desk = ref.read(talkDeskProvider);

  /// Whom the page has begun to talk with. Once is enough: after the end it is still
  /// there for a moment.
  ChatRef? _begun;

  /// Stays on the page while it goes away after the end.
  OngoingTalk? _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _begin();
  }

  /// The user has asked for somebody else, on the home screen for example.
  @override
  void didUpdateWidget(TalkPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _begin();
  }

  void _begin() {
    final chat = widget.chat;
    if (chat == _begun) return;
    final words = context.words;
    final isBegun = _desk.begin(
      chat,
      words: (machine) => talkWords(
        words,
        machine: machine.nameFor(words),
        isPhone: machine.kind == MachineKind.phone,
      ),
      language: Localizations.localeOf(context).toLanguageTag(),
    );
    if (isBegun) _begun = chat;
  }

  Future<void> _takePicture(OngoingTalk ongoing) async {
    _desk.isTakingPicture = true;
    try {
      await act(() async {
        final file = await ref
            .read(outsideProvider)
            .takePicture(chat: ongoing.chat);
        if (file != null) ongoing.talk.addFile(file);
      });
    } finally {
      _desk.isTakingPicture = false;
    }
  }

  void _end() {
    context.leave();
    _desk.end();
  }

  /// Goes on beside the chat, where the user can write.
  void _write(OngoingTalk ongoing) {
    final navigator = AppNavigator.of(context);
    final under = navigator.place.trailOf(Destination.chats).lastOrNull;
    final isThere =
        navigator.place.destination == Destination.chats &&
        under is ChatSpot &&
        ongoing.isIn(under.chat);
    if (isThere) {
      navigator.uncover();
    } else {
      navigator.go(Destination.chats, [
        ChatSpot(ongoing.chat, isToWrite: true),
      ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ongoing = _shown = _desk.now.watch(context) ?? _shown;
    final id = widget.chat.machineId;
    final isThere = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .any((machine) => machine.id == id);
    if (ongoing == null || !isThere) {
      return const FcPage(
        title: '',
        child: TroubleView(Trouble(TroubleKind.notFound)),
      );
    }
    final OngoingTalk(:talk, :machine) = ongoing;
    final words = context.words;
    final state = talk.state.watch(context);
    final agent = talk.chat.details.watch(context).agent;
    final look = TalkLook.of(
      state,
      words,
      agent: agent.name,
      machine: machine.nameFor(words),
      isPhone: machine.kind == MachineKind.phone,
    );
    final phase = state.phase;
    final isBlocked = phase is Blocked;
    // A live call hears by itself, so the offer is only for when the phone does.
    final recognition = ref.watch(ownRecognitionProvider);
    final own = recognition.state.watch(context);
    final declined = VoicePreferences(ref.watch(preferencesProvider))
        .declinedTinyAsr;
    // Also only before anything is said, because it takes the place of the words.
    final offered =
        !state.isLive && state.lines.isEmpty && !declined.watch(context)
        ? switch (own) {
            OwnRecognitionOff(:final bytes?) => bytes,
            _ => null,
          }
        : null;
    return FcBarePage(
      child: FcOverTopStrip(
        child: AgentTint(
          hue: hueOf(context, ref, machineId: id, agentId: widget.chat.agentId),
          child: FcVoiceView(
            state: look.state,
            status: look.status,
            note: look.hint,
            emoji: agent.emoji,
            level: levelOf(phase, ref.watch(speechProvider)),
            captions: [
              for (final line in state.lines)
                FcCaption(line.text, isUser: line.isUser),
            ],
            muted: state.isMuted,
            onMute: isBlocked ? null : (muted) => talk.mute(isMuted: muted),
            onPicture:
                !isBlocked &&
                    !state.isLive &&
                    machine.info.watch(context).can(Ability.attachments)
                ? () => _takePicture(ongoing)
                : null,
            pictureLabel: words.talkAddPicture,
            onKeyboard: () => _write(ongoing),
            onMinimize: context.leave,
            onInterrupt: switch (phase) {
              Starting() || Blocked() => null,
              Hearing() =>
                state.isMuted ||
                        !state.isLive && state.lines.lastOrNull?.isUser == true
                    ? talk.tap
                    : null,
              Thinking() =>
                state.ask == null && !state.isLive ? talk.tap : null,
              // It must not look as if a tap were a yes.
              Resting(reason: TalkRest.question) => null,
              Speaking() || Resting() => talk.tap,
            },
            card: switch (phase) {
              Blocked(:final obstacle) => _WayOut(
                obstacle,
                onRetry: talk.tap,
                onWrite: () => _write(ongoing),
              ),
              Resting(reason: TalkRest.question) => _Question(
                state.question ?? '',
                onAgree: talk.agree,
                onSkip: talk.tap,
              ),
              _ => switch (state.ask) {
                final item? => AskCard(item.ask, state: item.state),
                null when offered != null => FcFailure(
                  title: words.talkHearOffer,
                  text: words.talkHearOfferText(words.bytes(offered)),
                  icon: FcIcon.mic,
                  tone: FcTone.neutral,
                  action: words.settingsHearDownload,
                  onAction: () => unawaited(recognition.turnOn()),
                  other: words.bootStayOnLater,
                  onOther: () => declined.value = true,
                ),
                null => null,
              },
            },
            onEnd: _end,
          ),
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
