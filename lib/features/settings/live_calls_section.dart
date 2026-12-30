import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../accounts/model_card.dart' show companyName;
import 'choice_sheet.dart';

/// Who holds live calls with the agents of this phone, and with which voice.
class LiveCallsSection extends ConsumerStatefulWidget {
  const LiveCallsSection({super.key});

  @override
  ConsumerState<LiveCallsSection> createState() => _LiveCallsSectionState();
}

class _LiveCallsSectionState extends ConsumerState<LiveCallsSection>
    with Acting {
  VoiceCalls get _calls => ref.read(thisPhoneProvider).voiceCalls;

  Future<void> _choose() async {
    final words = context.words;
    final setup = _calls.setup.value;
    final names = {
      for (final view in ref.read(thisPhoneProvider).accounts.all.value)
        view.id: view.name,
    };
    final picked = await showChoiceSheet<CallChoice>(
      context,
      title: words.settingsCalls,
      chosen: setup.chosen,
      choices: [
        (
          value: CallChoice.automatic,
          title: words.settingsCallsAuto,
          subtitle: words.settingsCallsAutoText,
        ),
        for (final id in setup.providers)
          (value: CallChoice(id), title: names[id] ?? id, subtitle: null),
        (
          value: CallChoice.never,
          title: words.settingsCallsOff,
          subtitle: words.settingsCallsOffText,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    await act(() => _calls.choose(picked.value));
  }

  Future<void> _chooseModel() async {
    final words = context.words;
    final setup = _calls.setup.value;
    final picked = await showChoiceSheet<String?>(
      context,
      title: words.settingsCallsModel,
      chosen: setup.model,
      choices: [
        (
          value: null,
          title: words.settingsCallsAuto,
          subtitle: words.settingsCallsModelAutoText,
        ),
        for (final (:id, :name) in _modelsOf(setup))
          (value: id, title: name, subtitle: null),
      ],
    );
    if (picked == null || !mounted) return;
    await act(() => _calls.chooseModel(picked.value));
  }

  /// Several accounts can have the same model.
  static Iterable<({String id, String name})> _modelsOf(CallSetup setup) => {
    for (final (provider: _, :id, :name) in setup.models) (id: id, name: name),
  };

  /// One that was typed in or came from an older version may not be listed.
  static String? _nameOf(CallSetup setup) => switch (setup.model) {
    null => null,
    final id =>
      _modelsOf(setup).where((model) => model.id == id).firstOrNull?.name ?? id,
  };

  Future<void> _chooseVoice() async {
    final words = context.words;
    final setup = _calls.setup.value;
    final picked = await showChoiceSheet<String?>(
      context,
      title: words.settingsCallsVoice,
      chosen: setup.voice,
      choices: [
        (value: null, title: words.settingsCallsAuto, subtitle: null),
        for (final name in setup.voices)
          (value: name, title: name, subtitle: null),
      ],
    );
    if (picked == null || !mounted) return;
    await act(() => _calls.chooseVoice(picked.value));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final setup = ref.watch(thisPhoneProvider).voiceCalls.setup.watch(context);
    final CallSetup(:chosen, :providers) = setup;
    final isPlain =
        chosen == CallChoice.automatic || chosen == CallChoice.never;
    final isGone = !isPlain && !providers.contains(chosen.id);
    if (providers.isEmpty && !isGone) {
      // Nothing to offer where the company that can is not offered.
      final isInChina = ref
          .watch(thisPhoneProvider)
          .accounts
          .isInMainlandChina
          .watch(context);
      if (isInChina) return const SizedBox.shrink();
      return FcSection(
        header: words.settingsCalls,
        footer: words.settingsCallsNone,
        children: [
          FcButtonRow(
            label: words.accountsConnectCompany('Google Gemini'),
            icon: FcIcon.add,
            onPressed: () =>
                AppNavigator.of(context).cover(const AddAccountCover('gemini')),
          ),
        ],
      );
    }
    return FcSection(
      header: words.settingsCalls,
      footer: words.settingsCallsText,
      children: [
        FcRow(
          icon: FcIcon.talk,
          title: words.settingsCallsBy,
          value: switch (chosen) {
            CallChoice.automatic => words.settingsCallsAuto,
            CallChoice.never => words.settingsCallsOff,
            _ => companyName(context, ref, chosen.id),
          },
          subtitle: isGone
              ? words.accountsNotConnected(companyName(context, ref, chosen.id))
              : null,
          subtitleTone: isGone ? FcTone.danger : null,
          busy: isBusy(),
          onTap: _choose,
        ),
        if (setup.models.isNotEmpty && chosen != CallChoice.never)
          FcRow(
            icon: FcIcon.model,
            title: words.settingsCallsModel,
            value: _nameOf(setup) ?? words.settingsCallsAuto,
            onTap: _chooseModel,
          ),
        if (setup.voices.isNotEmpty && chosen != CallChoice.never)
          FcRow(
            icon: FcIcon.speaker,
            title: words.settingsCallsVoice,
            value: setup.voice ?? words.settingsCallsAuto,
            onTap: _chooseVoice,
          ),
      ],
    );
  }
}
