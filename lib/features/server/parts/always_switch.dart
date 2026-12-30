import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../this_phone/parts/phone_state.dart';
import '../power_mode.dart';

/// Whether the agents answer all the time, in one sentence. `ServerSwitch` has
/// the state and the finer choices.
class AlwaysSwitch extends ConsumerStatefulWidget {
  const AlwaysSwitch({super.key});

  @override
  ConsumerState<AlwaysSwitch> createState() => _AlwaysSwitchState();
}

class _AlwaysSwitchState extends ConsumerState<AlwaysSwitch>
    with Acting<AlwaysSwitch> {
  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final mode = PowerMode.of(settings);
    return FcSection(
      children: [
        FcSwitchRow(
          icon: FcIcon.timer,
          iconTone: FcTone.neutral,
          title: words.serverSwitch,
          subtitle: switch (mode) {
            PowerMode.off => words.serverSwitchOff,
            PowerMode.whileCharging => words.serverAlwaysCharging,
            PowerMode.always when ref.watch(factsProvider).isAndroid =>
              words.serverAlways,
            PowerMode.always => words.serverSwitchOnApple,
          },
          value: mode.isOn,
          onChanged: PhoneLook.watch(context, ref).isReady
              ? (isOn) => act(
                  () => settings.set(
                    PowerMode.path,
                    (isOn ? PowerMode.always : PowerMode.off).setting,
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
