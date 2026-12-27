import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// That the agents of this phone hold back to spare the battery, why, and what
/// that means. Takes no room while they do not.
class SavingRow extends ConsumerWidget {
  const SavingRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final energy = ref.watch(thisPhoneProvider).energy.watch(context);
    final why = switch (energy.reason) {
      EnergyReason.lowPowerMode =>
        ref.watch(factsProvider).isAndroid
            ? words.phoneSavingMode
            : words.phoneSavingModeApple,
      EnergyReason.lowBattery => words.phoneSavingLow,
      EnergyReason.warm => words.phoneSavingWarm,
      EnergyReason.emptyBattery => words.phonePausedEmpty,
      EnergyReason.overheated => words.phonePausedHot,
      EnergyReason.usual || EnergyReason.charging => null,
    };
    if (!energy.isSaving || why == null) {
      return const SizedBox(width: double.infinity);
    }
    return FcSection(
      footer: !energy.isPaused
          ? words.phoneSavingMeans
          : energy.reason == EnergyReason.overheated
          ? words.phonePausedMeansHot
          : words.phonePausedMeansEmpty,
      children: [
        FcRow(
          icon: FcIcon.battery,
          iconTone: FcTone.info,
          title: energy.isPaused ? words.phonePaused : words.phoneSaving,
          subtitle: why,
        ),
      ],
    );
  }
}
