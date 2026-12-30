import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/services/own_recognition.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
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
      _MediaRow(MediaTask.transcribe),
      _MediaRow(MediaTask.makeImages),
    ],
  );
}

class _MediaRow extends ConsumerStatefulWidget {
  const _MediaRow(this.task);

  final MediaTask task;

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
    final picked = await showFcSheet<_Picked>(
      context,
      title: context.words.mediaTitle(widget.task),
      builder: (_) => _MediaSheet(widget.task, _canPhone),
    );
    if (!mounted) return;
    switch (picked) {
      case null:
        return;
      case _Picked(choice: null):
        navigator.cover(const AddAccountCover());
      case _Picked(:final choice?):
        if (choice == MediaChoice.thisPhone && !await _mayListen()) return;
        if (!mounted) return;
        final hasMissed = ref.read(preferencesProvider).hasMissedVoice;
        await act(() async {
          await ref
              .read(thisPhoneProvider)
              .mediaWork
              .choose(widget.task, choice);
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

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ThisPhone(:mediaWork, :accounts) = ref.watch(thisPhoneProvider);
    final setup = _setupOf(context, ref, widget.task);
    final chosen = setup.chosen;
    final first = setup.first;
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

/// With TinyASR also a phone can write down recordings whose system cannot.
MediaSetup _setupOf(BuildContext context, WidgetRef ref, MediaTask task) {
  final setup = ref.watch(thisPhoneProvider).mediaWork.of(task).watch(context);
  final own = ref.watch(ownRecognitionProvider).state.watch(context);
  if (task != MediaTask.transcribe || own is! OwnRecognitionReady) return setup;
  final AppFacts(:isAndroid, :systemVersion) = ref.watch(factsProvider);
  final version = int.tryParse(systemVersion.split('.').first) ?? 0;
  // Older ones do not open the voice notes of messengers.
  if (isAndroid && version < 10) return setup;
  return MediaSetup(
    chosen: setup.chosen,
    providers: setup.providers,
    servers: setup.servers,
    hasPhone: true,
  );
}

/// What the sheet ends with. Without a choice, the user wants to add an account.
final class _Picked {
  const _Picked([this.choice]);

  final MediaChoice? choice;
}

class _MediaSheet extends ConsumerWidget {
  const _MediaSheet(this.task, this.canPhone);

  final MediaTask task;
  final ValueNotifier<bool?> canPhone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final setup = _setupOf(context, ref, task);
    final isVoice = task == MediaTask.transcribe;
    FcCheckRow row(MediaChoice choice, {String? subtitle}) => FcCheckRow.single(
      title: words.mediaChoice(
        task,
        choice,
        companyName(context, ref, choice.id),
      ),
      subtitle: subtitle,
      selected: setup.chosen == choice,
      onTap: () => Navigator.pop(context, _Picked(choice)),
    );
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FcSection(
              children: [
                row(MediaChoice.automatic),
                for (final id in setup.providers) row(MediaChoice(id)),
                for (final id in setup.servers)
                  row(MediaChoice(id), subtitle: words.accountsVoiceServer),
                if (setup.hasPhone)
                  ValueListenableBuilder(
                    valueListenable: canPhone,
                    builder: (_, can, _) => row(
                      MediaChoice.thisPhone,
                      subtitle: can ?? true
                          ? words.accountsMediaPhoneText
                          : words.accountsMediaPhoneLanguage,
                    ),
                  ),
                row(MediaChoice.never),
              ],
            ),
            if (setup.providers.isEmpty)
              FcSection(
                header: words.accountsMediaNeeds,
                footer:
                    ref
                        .watch(thisPhoneProvider)
                        .accounts
                        .isInMainlandChina
                        .watch(context)
                    ? isVoice
                          ? words.accountsVoiceWhoInChina
                          : words.accountsPicturesWhoInChina
                    : isVoice
                    ? words.accountsVoiceWho
                    : words.accountsPicturesWho,
                children: [
                  FcButtonRow(
                    label: words.accountsAdd,
                    icon: FcIcon.add,
                    onPressed: () => Navigator.pop(context, const _Picked()),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

extension on Words {
  String mediaTitle(MediaTask task) => switch (task) {
    MediaTask.transcribe => accountsVoiceNotes,
    MediaTask.makeImages => accountsPictures,
  };

  String mediaChoice(MediaTask task, MediaChoice choice, String company) =>
      switch (choice) {
        MediaChoice.automatic => accountsMediaAuto,
        MediaChoice.thisPhone => accountsMediaPhone,
        MediaChoice.never =>
          task == MediaTask.transcribe
              ? accountsVoiceNever
              : accountsPicturesNever,
        _ => company,
      };
}
