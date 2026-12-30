import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'media_sheet.dart';
import 'media_words.dart';
import 'model_card.dart';

final Logger _log = Logger('app.accounts');

/// Which account writes down voice notes and which one makes pictures. A
/// recording may go to a company the agent does not use, so the page says to
/// whom.
class MediaChoices extends StatelessWidget {
  const MediaChoices({super.key});

  @override
  Widget build(BuildContext context) => FcSection(
    header: context.words.accountsMedia,
    footer: context.words.accountsMediaText,
    children: const [
      _MediaRow(MediaTask.makeImages),
      _MediaRow(MediaTask.transcribe),
    ],
  );
}

/// What else the account with [accountId] does with the same key or sign-in.
/// Nothing for one that only chats.
class MediaOfAccount extends ConsumerWidget {
  const MediaOfAccount(this.accountId, {super.key});

  final String accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.watch(thisPhoneProvider).mediaWork;
    final tasks = [
      for (final task in const [MediaTask.makeImages, MediaTask.transcribe])
        if (work.of(task).watch(context).offersOf(accountId).isNotEmpty ||
            // Its users expect it, so the row says why it is not there.
            accountId == 'chatgpt' && task == MediaTask.makeImages)
          task,
    ];
    if (tasks.isEmpty) return const SizedBox.shrink();
    final hasAny = tasks.any(
      (task) => work.of(task).value.offersOf(accountId).isNotEmpty,
    );
    return FcSection(
      header: hasAny ? context.words.accountsAlso : null,
      children: [
        for (final task in tasks) _MediaRow(task, accountId: accountId),
      ],
    );
  }
}

class _MediaRow extends ConsumerStatefulWidget {
  const _MediaRow(this.task, {this.accountId});

  final MediaTask task;

  /// On the page of this account. Null where it is about all of them.
  final String? accountId;

  @override
  ConsumerState<_MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends ConsumerState<_MediaRow> with Acting {
  /// False when the phone lacks the language of the user, null when nobody
  /// knows. Asked only when it matters, because some phones take seconds.
  final ValueNotifier<bool?> _canPhone = ValueNotifier(null);
  bool _isAsked = false;

  @override
  void dispose() {
    _canPhone.dispose();
    super.dispose();
  }

  Future<void> _askPhone() async {
    _isAsked = true;
    try {
      final can = await ref.read(speechProvider).writesDown();
      if (mounted) _canPhone.value = can;
    } on Object catch (error) {
      _log.info('The phone does not say what it can write down: $error');
    }
  }

  Future<void> _choose() async {
    final navigator = AppNavigator.of(context);
    if (widget.task == MediaTask.transcribe) unawaited(_askPhone());
    final picked = await showFcSheet<MediaPicked>(
      context,
      title: context.words.mediaTitle(widget.task),
      initial: 0.6,
      builder: (_) =>
          MediaSheet(widget.task, _canPhone, first: widget.accountId),
    );
    if (!mounted) return;
    switch (picked) {
      case null:
        return;
      case PickedConnect(:final cover):
        navigator.cover(cover);
      case PickedMedia(:final choice, :final model):
        if (choice == MediaChoice.thisPhone && !await _mayListen()) return;
        if (!mounted) return;
        final hasMissed = ref.read(preferencesProvider).hasMissedVoice;
        await act(() async {
          await ref
              .read(thisPhoneProvider)
              .mediaWork
              .choose(widget.task, choice, model: model);
          if (widget.task == MediaTask.transcribe) hasMissed.value = false;
        });
    }
  }

  /// Nobody asks for the permission when a voice note arrives, and without it
  /// nothing would be written down. So the phone listens for a moment now.
  Future<bool> _mayListen() async {
    try {
      final listening = await ref.read(speechProvider).listen();
      await listening.cancel();
      return true;
    } on SpeechUnavailable catch (error) {
      // It is allowed already when something else has the microphone.
      if (error.obstacle == SpeechObstacle.busy) return true;
      if (!mounted) return false;
      final words = context.words;
      final outside = ref.read(outsideProvider);
      final isForbidden = error.obstacle == SpeechObstacle.notAllowed;
      showFcNotice(
        context,
        isForbidden ? words.chatNoMic : words.accountsMediaPhoneCannot,
        icon: FcIcon.micOff,
        action: isForbidden ? words.chatOpenSettings : null,
        onAction: isForbidden
            ? () => unawaited(outside.openSystemSettings())
            : null,
      );
      return false;
    }
  }

  /// What the account of the page does or could do.
  Widget _ofAccount(BuildContext context, String id) {
    final words = context.words;
    final setup = ref
        .watch(thisPhoneProvider)
        .mediaWork
        .of(widget.task)
        .watch(context);
    final inUse = setup.inUse;
    final isVoice = widget.task == MediaTask.transcribe;
    return FcRow(
      icon: isVoice ? FcIcon.mic : FcIcon.image,
      title: words.mediaTitle(widget.task),
      subtitle: switch (setup.offersOf(id).firstOrNull) {
        null => words.accountsNotInPlan,
        _ when inUse != null && inUse.provider == id => inUse.name,
        final offer => words.accountsMediaCould(offer.name),
      },
      busy: isBusy(),
      onTap: () => unawaited(_choose()),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.accountId case final id?) return _ofAccount(context, id);
    final words = context.words;
    final ThisPhone(:mediaWork, :accounts) = ref.watch(thisPhoneProvider);
    final setup = mediaWork.of(widget.task).watch(context);
    final chosen = setup.chosen;
    final first = setup.first;
    final inUse = setup.inUse;
    // Where nobody is known to do it, one's own server is asked first.
    final server = chosen == MediaChoice.automatic && first == null
        ? setup.servers.firstOrNull
        : null;
    final account = accounts.all
        .watch(context)
        .where((view) => view.id == chosen.id && view.isConfigured)
        .firstOrNull;
    final isVoice = widget.task == MediaTask.transcribe;
    // A server of one's own is asked to write down recordings, although nobody
    // can know whether it does.
    final isTried = isVoice && (account?.isCustom ?? false);
    final choice = words.mediaChoice(
      widget.task,
      chosen,
      companyName(context, ref, chosen.id),
    );
    final hasMissed = ref
        .watch(preferencesProvider)
        .hasMissedVoice
        .watch(context);
    if (isVoice && setup.isByPhone && !_isAsked) unawaited(_askPhone());
    return ValueListenableBuilder(
      valueListenable: _canPhone,
      builder: (context, canPhone, _) {
        final (about, isMissing) = switch (chosen) {
          _ when isVoice && setup.isByPhone && hasMissed => (
            words.accountsMediaPhoneMissed,
            true,
          ),
          _ when server != null => (
            words.accountsVoiceToServer(companyName(context, ref, server)),
            false,
          ),
          _ when isVoice && setup.isByPhone && canPhone == false => (
            words.accountsMediaPhoneLanguage,
            true,
          ),
          MediaChoice.never => (choice, false),
          MediaChoice.thisPhone => (
            setup.hasPhone ? choice : words.accountsMediaNeeds,
            !setup.hasPhone,
          ),
          _ when inUse != null && !isVoice => (
            words.accountsMediaNow(
              inUse.name,
              companyName(context, ref, inUse.provider),
            ),
            false,
          ),
          MediaChoice.automatic when first != null => (
            isVoice
                ? words.accountsVoiceTo(companyName(context, ref, first))
                : words.accountsPicturesBy(companyName(context, ref, first)),
            false,
          ),
          MediaChoice.automatic when setup.hasPhone => (
            words.accountsVoiceByPhone,
            false,
          ),
          MediaChoice.automatic => (words.accountsMediaNeeds, false),
          _ when first != null || isTried => (choice, false),
          _ => (
            account == null
                ? words.accountsNotConnected(
                    companyName(context, ref, chosen.id),
                  )
                : words.accountsMediaGone(companyName(context, ref, chosen.id)),
            true,
          ),
        };
        return FcRow(
          icon: isVoice ? FcIcon.mic : FcIcon.image,
          title: words.mediaTitle(widget.task),
          subtitle: about,
          subtitleTone: isMissing ? FcTone.danger : null,
          busy: isBusy(),
          onTap: () => unawaited(_choose()),
        );
      },
    );
  }
}
