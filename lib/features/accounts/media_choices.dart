import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/services/app_services.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'model_card.dart';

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
  Future<void> _choose() async {
    final navigator = AppNavigator.of(context);
    final picked = await showFcSheet<_Picked>(
      context,
      title: context.words.mediaTitle(widget.task),
      builder: (_) => _MediaSheet(widget.task),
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
        await act(
          () =>
              ref.read(thisPhoneProvider).mediaWork.choose(widget.task, choice),
        );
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
    final setup = mediaWork.of(widget.task).watch(context);
    final chosen = setup.chosen;
    final first = setup.first;
    // A server of one's own may do it, although nobody can know that.
    final isOwn = accounts.all
        .watch(context)
        .any(
          (view) => view.id == chosen.id && view.isCustom && view.isConfigured,
        );
    final isVoice = widget.task == MediaTask.transcribe;
    final choice = words.mediaChoice(
      widget.task,
      chosen,
      companyName(context, ref, chosen.id),
    );
    final (about, isMissing) = switch (chosen) {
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
      _ when first != null || isOwn => (choice, false),
      _ => (
        words.accountsMediaGone(companyName(context, ref, chosen.id)),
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
  }
}

/// What the sheet ends with. Without a choice, the user wants to add an account.
final class _Picked {
  const _Picked([this.choice]);

  final MediaChoice? choice;
}

class _MediaSheet extends ConsumerWidget {
  const _MediaSheet(this.task);

  final MediaTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final setup = ref
        .watch(thisPhoneProvider)
        .mediaWork
        .of(task)
        .watch(context);
    final isVoice = task == MediaTask.transcribe;
    FcCheckRow row(MediaChoice choice, {String? subtitle, Widget? leading}) =>
        FcCheckRow.single(
          leading: leading,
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
                for (final id in setup.providers)
                  row(
                    MediaChoice(id),
                    leading: Mark.provider(
                      id,
                      name: companyName(context, ref, id),
                    ),
                  ),
                if (setup.hasPhone)
                  row(
                    MediaChoice.thisPhone,
                    subtitle: words.accountsMediaPhoneText,
                  ),
                row(MediaChoice.never),
              ],
            ),
            if (setup.providers.isEmpty)
              FcSection(
                header: words.accountsMediaNeeds,
                footer: isVoice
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
