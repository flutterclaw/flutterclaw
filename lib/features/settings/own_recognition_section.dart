import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/services/own_recognition.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// Turns TinyASR on, which downloads what it needs. Nothing on a phone that
/// cannot run it.
class OwnRecognitionSection extends ConsumerWidget {
  const OwnRecognitionSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final recognition = ref.watch(ownRecognitionProvider);
    final state = recognition.state.watch(context);
    if (state is OwnRecognitionImpossible) return const SizedBox.shrink();
    return FcSection(
      footer: words.settingsHearText,
      children: [
        FcSwitchRow(
          icon: FcIcon.phone,
          title: words.settingsHear,
          subtitle: _about(words, state),
          value: state.isOn,
          onChanged: switch (state) {
            OwnRecognitionOff(bytes: null) => null,
            _ => (isOn) => unawaited(
              isOn ? recognition.turnOn() : recognition.turnOff(),
            ),
          },
        ),
        if (state case OwnRecognitionLoading(:final done))
          FcRowSurface(
            child: FcProgress(value: done, label: words.settingsHearDownload),
          ),
        if (state case OwnRecognitionMissing(bytes: _?, :final trouble))
          FcButtonRow(
            label: trouble == null
                ? words.settingsHearDownload
                : words.appTryAgain,
            icon: FcIcon.download,
            onPressed: () => unawaited(recognition.turnOn()),
          ),
      ],
    );
  }

  static String _about(Words words, OwnRecognitionState state) =>
      switch (state) {
        OwnRecognitionOff(:final bytes?) => words.settingsHearSize(
          words.bytes(bytes),
        ),
        OwnRecognitionLoading(:final done) => words.settingsHearLoading(
          words.percent(done),
        ),
        OwnRecognitionMissing(bytes: _?, trouble: DownloadTrouble.connection) =>
          words.settingsHearNoConnection,
        OwnRecognitionMissing(bytes: _?, trouble: DownloadTrouble.noSpace) =>
          words.settingsHearNoSpace,
        OwnRecognitionMissing(:final bytes?) => words.settingsHearOther(
          words.bytes(bytes),
        ),
        OwnRecognitionReady() => words.settingsHearReady,
        _ => words.settingsHearUnknown,
      };
}
