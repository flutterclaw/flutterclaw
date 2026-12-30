import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/models/model_rows.dart';
import '../../app/services/app_services.dart';
import '../../app/services/own_recognition.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'media_words.dart';
import 'model_card.dart';

/// With TinyASR also a phone can write down recordings whose system cannot.
MediaSetup setupOf(BuildContext context, WidgetRef ref, MediaTask task) {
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

/// What a [MediaSheet] ends with.
sealed class MediaPicked {
  const MediaPicked();
}

final class PickedMedia extends MediaPicked {
  const PickedMedia(this.choice, {this.model});

  final MediaChoice choice;

  /// Null leaves the model to the account.
  final String? model;
}

/// The user wants to connect an account, which leads to [cover].
final class PickedConnect extends MediaPicked {
  const PickedConnect(this.cover);

  final Cover cover;
}

/// Who writes down voice notes or makes pictures, and with which model: those of
/// all accounts, without another sign-in.
class MediaSheet extends ConsumerWidget {
  const MediaSheet(this.task, this.canPhone, {this.first, super.key});

  final MediaTask task;

  /// False when the phone lacks the language of the user, null when nobody
  /// knows.
  final ValueNotifier<bool?> canPhone;

  /// Id of the account that comes first, because the user looks at it.
  final String? first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final setup = setupOf(context, ref, task);
    final chosen = setup.chosen;
    final inUse = setup.inUse;
    final accounts = {
      if (setup.offersOf(first ?? '').isNotEmpty) ?first,
      ...setup.providers,
      for (final offer in setup.offers) offer.provider,
    };
    void pick(MediaPicked picked) => Navigator.pop(context, picked);
    FcCheckRow row(MediaChoice choice, {String? subtitle}) => FcCheckRow.single(
      title: words.mediaChoice(
        task,
        choice,
        companyName(context, ref, choice.id),
      ),
      subtitle: subtitle,
      selected: chosen == choice,
      onTap: () => pick(PickedMedia(choice)),
    );
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            FcSection(
              children: [
                row(
                  MediaChoice.automatic,
                  subtitle: chosen == MediaChoice.automatic && inUse != null
                      ? words.accountsMediaNow(
                          inUse.name,
                          companyName(context, ref, inUse.provider),
                        )
                      : null,
                ),
                // Nobody knows the models of these.
                for (final id in accounts)
                  if (setup.offersOf(id).isEmpty) row(MediaChoice(id)),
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
            for (final id in accounts)
              if (setup.offersOf(id) case final offers when offers.isNotEmpty)
                _Offers(
                  key: ValueKey(id),
                  header: companyName(context, ref, id),
                  offers: offers,
                  chosen: chosen.id == id ? inUse : null,
                  onChosen: (offer) =>
                      pick(PickedMedia(MediaChoice(id), model: offer.id)),
                ),
            _Others(
              task: task,
              isNeeded: accounts.isEmpty,
              onConnect: (cover) => pick(PickedConnect(cover)),
            ),
            const SizedBox(height: FcSpace.x6),
          ],
        ),
      ),
    );
  }
}

/// The models of one account, the best ones first.
class _Offers extends StatefulWidget {
  const _Offers({
    required this.header,
    required this.offers,
    required this.chosen,
    required this.onChosen,
    super.key,
  });

  final String header;
  final List<MediaOffer> offers;

  /// Null when the user has chosen something else.
  final MediaOffer? chosen;
  final ValueChanged<MediaOffer> onChosen;

  @override
  State<_Offers> createState() => _OffersState();
}

class _OffersState extends State<_Offers> {
  static const int _shown = 3;

  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final offers = widget.offers;
    // One more behind a fold would be as long as the fold.
    final folds = offers.length > _shown + 1;
    final first = folds ? offers.take(_shown).toList() : offers;
    final chosen = widget.chosen;
    return FcSection(
      header: widget.header,
      children: [
        for (final offer in [
          ...first,
          if (folds && !_isOpen && chosen != null && !first.contains(chosen))
            chosen,
          if (_isOpen) ...offers.skip(_shown),
        ])
          FcCheckRow.single(
            key: ValueKey(offer.id),
            title: offer.name,
            subtitle: switch (offer.perImage) {
              final price? => words.accountsPerPicture(words.dollars(price)),
              null => null,
            },
            selected: offer == chosen,
            onTap: () => widget.onChosen(offer),
          ),
        if (folds)
          ModelsRow(
            title: words.accountsMediaMore,
            count: offers.length - _shown,
            isOpen: _isOpen,
            onTap: () => setState(() => _isOpen = !_isOpen),
          ),
      ],
    );
  }
}

/// Which other accounts can do it, and the way to connect one: when none can, or
/// when it looks as if one could that does not.
class _Others extends ConsumerWidget {
  const _Others({
    required this.task,
    required this.isNeeded,
    required this.onConnect,
  });

  final MediaTask task;
  final bool isNeeded;
  final ValueChanged<Cover> onConnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final isInChina = accounts.isInMainlandChina.watch(context);
    bool has(String id) => accounts.all
        .watch(context)
        .any((view) => view.id == id && view.isConfigured);
    final isVoice = task == MediaTask.transcribe;
    // People think of their plan first when they want pictures.
    final hasOnlyPlan = has('chatgpt') && !has('openai');
    if (!isNeeded && !hasOnlyPlan) return const SizedBox.shrink();
    final who = switch ((isVoice, isInChina)) {
      (true, true) => words.accountsVoiceWhoInChina,
      (false, true) => words.accountsPicturesWhoInChina,
      (true, false) => words.accountsVoiceWho,
      (false, false) => words.accountsPicturesWho,
    };
    return FcSection(
      header: isNeeded ? words.accountsMediaNeeds : null,
      footer: [
        if (hasOnlyPlan)
          isVoice ? words.accountsVoicePlan : words.accountsPicturesPlan,
        if (isNeeded) who,
      ].join('\n\n'),
      children: [
        if (hasOnlyPlan && !isInChina)
          FcButtonRow(
            label: words.accountsMediaKey,
            icon: FcIcon.key,
            onPressed: () => onConnect(const AddAccountCover('openai')),
          ),
        if (isNeeded || isInChina)
          FcButtonRow(
            label: words.accountsAdd,
            icon: FcIcon.add,
            onPressed: () => onConnect(const AddAccountCover()),
          ),
      ],
    );
  }
}
