import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/outside.dart' show ServiceRun, ServiceStart;
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../this_phone/parts/phone_state.dart';
import '../background.dart';
import '../power_mode.dart';

/// The name of the phone, whether its agents answer, and since when.
class _State extends ConsumerWidget {
  const _State(this.background);

  final Background background;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final facts = ref.watch(factsProvider);
    final phone = ref.watch(thisPhoneProvider);
    final look = PhoneLook.watch(context, ref);
    final server = ref.watch(serverWatchProvider);
    final isServed = server.isServed.watch(context);
    final condition = server.condition.watch(context);
    final (state, tone) = !look.isReady || look.tone == FcTone.danger
        ? (look.label, look.tone)
        : switch (PowerMode.of(phone.settings)) {
            PowerMode.off => (words.serverOff, FcTone.neutral),
            _ when isServed => (
              switch (background.run) {
                final run? => wordsOfRun(run, words, When.of(context)),
                null => words.serverOn,
              },
              FcTone.success,
            ),
            final mode when !mode.isDue(condition) => (
              words.serverWaitsForCharger,
              FcTone.neutral,
            ),
            // It starts a moment after the agents.
            _ when !background.isKnown => (words.phoneStarting, FcTone.neutral),
            _ => (words.serverNotRunning, FcTone.neutral),
          };
    return FcRow(
      icon: FcIcon.server,
      iconTone: tone,
      title: facts.deviceName,
      subtitle: state,
      subtitleTone: tone == FcTone.neutral ? null : tone,
    );
  }
}

/// "On since yesterday, 23:10. The phone was turned on then."
String wordsOfRun(ServiceRun run, Words words, When when) {
  final since = when.within.full(run.since);
  final reason = switch (run.start) {
    // Nothing to explain: the user did it.
    ServiceStart.app => null,
    ServiceStart.phoneOn => words.serverStartedPhone,
    ServiceStart.update => words.serverStartedUpdate,
    ServiceStart.charger => words.serverStartedCharger,
    ServiceStart.recovery => words.serverStartedRecovery,
    ServiceStart.system => words.serverStartedSystem,
  };
  return reason == null
      ? words.serverSince(since)
      : words.serverSinceBy(since, reason);
}

/// Turns this phone into a server and back. An iPhone also gets the page that
/// keeps the screen on, which nothing but its owner ends.
class ServerSwitch extends ConsumerStatefulWidget {
  const ServerSwitch(this.background, {super.key});

  final Background background;

  @override
  ConsumerState<ServerSwitch> createState() => _ServerSwitchState();
}

class _ServerSwitchState extends ConsumerState<ServerSwitch>
    with Acting<ServerSwitch> {
  void _set(PowerMode mode) => act(
    key: mode,
    () =>
        ref.read(thisPhoneProvider).settings.set(PowerMode.path, mode.setting),
  );

  Future<void> _start() => act(
    key: 'start',
    () => PowerMode.start(
      ref.read(thisPhoneProvider).settings,
      ref.read(serverWatchProvider),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final phone = ref.watch(thisPhoneProvider);
    phone.settings.all.watch(context);
    final mode = PowerMode.of(phone.settings);
    final isReady = PhoneLook.watch(context, ref).isReady;
    final server = ref.watch(serverWatchProvider);
    final isStopped =
        isReady &&
        widget.background.isKnown &&
        !server.isServed.watch(context) &&
        mode.isDue(server.condition.watch(context));
    return FcSection(
      footer: isAndroid || !mode.isOn ? null : words.serverApple,
      children: [
        _State(widget.background),
        if (isStopped)
          FcButtonRow(
            icon: FcIcon.play,
            label: words.serverStart,
            subtitle: words.serverStartWhy,
            busy: isBusy('start'),
            onPressed: () => unawaited(_start()),
          ),
        FcSwitchRow(
          icon: FcIcon.timer,
          iconTone: FcTone.neutral,
          title: words.serverSwitch,
          subtitle: !mode.isOn
              ? words.serverSwitchOff
              : isAndroid
              ? words.serverSwitchOn
              : words.serverSwitchOnApple,
          value: mode.isOn,
          onChanged: isReady
              ? (isOn) => _set(isOn ? PowerMode.always : PowerMode.off)
              : null,
        ),
        if (mode.isOn)
          FcSwitchRow(
            icon: FcIcon.battery,
            iconTone: FcTone.neutral,
            title: words.serverCharging,
            subtitle: isAndroid
                ? words.serverChargingWhy
                : words.serverChargingWhyApple,
            value: mode == PowerMode.whileCharging,
            onChanged: isReady
                ? (isOnly) =>
                      _set(isOnly ? PowerMode.whileCharging : PowerMode.always)
                : null,
          ),
        if (!isAndroid)
          FcRow(
            icon: FcIcon.server,
            iconTone: FcTone.neutral,
            title: words.serverMode,
            subtitle: words.serverModeWhy,
            onTap: () => context.cover(const ServerModeCover()),
          ),
      ],
    );
  }
}
