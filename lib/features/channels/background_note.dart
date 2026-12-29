import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../server/background.dart';
import '../server/power_mode.dart';

/// That messages only come in while the phone lets the app run, what that means
/// here, and the one thing that helps now.
class BackgroundNote extends ConsumerWidget {
  const BackgroundNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: ref.watch(factsProvider).isAndroid
              ? WithBackground(
                  builder: (context, background) =>
                      _onAndroid(context, ref, background),
                )
              : FcBanner(
                  tone: FcTone.info,
                  text: context.words.channelsBackgroundIos,
                  action: context.words.serverMode,
                  onAction: () => context.cover(const ServerModeCover()),
                ),
        ),
      ),
    );
  }

  static Widget _onAndroid(
    BuildContext context,
    WidgetRef ref,
    Background background,
  ) {
    final words = context.words;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final isOn = PowerMode.of(settings).isOn;
    if (isOn && background.isFree == false) {
      return FcBanner(
        tone: FcTone.needsYou,
        text: words.serverBatteryHeldWhy,
        action: words.channelsBackgroundAllow,
        onAction: () => unawaited(
          attempt(context, ref.read(outsideProvider).askForBackground),
        ),
      );
    }
    return FcBanner(
      tone: FcTone.info,
      text: isOn ? words.channelsBackgroundAndroid : words.serverSwitchOff,
      action: words.channelsBackgroundSetUp,
      onAction: () => context.open(const ThisPhoneSpot()),
    );
  }
}
