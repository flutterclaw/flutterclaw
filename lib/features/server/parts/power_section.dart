import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show Heat, PhoneReadings;
import 'package:flutter/widgets.dart';

import '../../../app/look/outage.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/outside.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../settings/choice_sheet.dart';
import '../background.dart';
import 'plugged_in.dart';

/// Where the power comes from, how much of it the agents may use, and why they
/// were gone when the phone ended them.
class ServerPower extends ConsumerStatefulWidget {
  const ServerPower(this.background, {super.key});

  final Background background;

  @override
  ConsumerState<ServerPower> createState() => _ServerPowerState();
}

class _ServerPowerState extends ConsumerState<ServerPower>
    with Acting<ServerPower> {
  static const String _path = 'energy.reliability';

  List<Choice<String>> _choices(Words words) => [
    (
      value: 'auto',
      title: words.settingsSystemDefault,
      subtitle: words.settingsSetReliabilityAuto,
    ),
    (
      value: 'maximum',
      title: words.settingsSetReliabilityMaximum,
      subtitle: words.settingsSetReliabilityMaximumMore,
    ),
    (
      value: 'saving',
      title: words.settingsSetReliabilitySaving,
      subtitle: words.settingsSetReliabilitySavingMore,
    ),
  ];

  Future<void> _choose(String chosen) async {
    final next = await showChoiceSheet(
      context,
      title: context.words.settingsSetReliability,
      choices: _choices(context.words),
      chosen: chosen,
    );
    if (next == null || next.value == chosen || !mounted) return;
    final settings = ref.read(thisPhoneProvider).settings;
    await act(() => settings.set(_path, next.value));
  }

  static ({String title, String? subtitle}) _battery(
    PhoneReadings readings,
    Words words,
  ) {
    final percent = words.percent(readings.battery ?? 0);
    return (
      title: readings.isFull
          ? words.serverBatteryFull
          : readings.isCharging
          ? words.serverChargingAt(percent)
          : words.serverBatteryAt(percent),
      subtitle: readings.heat.index >= Heat.hot.index
          ? words.serverHot
          : readings.isCharging || readings.isFull
          ? null
          : words.serverChargerBest,
    );
  }

  static String _why(UnwantedStop stop, Words words, When when) {
    final at = when.full(stop.at);
    return switch (stop.reason) {
      StopReason.memory => words.phoneStoppedMemory(at),
      StopReason.failure => words.phoneStoppedFailure(at),
      StopReason.system => words.phoneStoppedSystem(at),
    };
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final Background(:readings, :isFree, :run, :stop) = widget.background;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final chosen = '${settings[_path] ?? 'auto'}';
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final battery = readings?.battery == null
        ? null
        : _battery(readings!, words);
    return FcSection(
      header: words.serverPower,
      children: [
        if (battery != null)
          FcRow(
            icon: FcIcon.battery,
            iconTone: (readings?.isCharging ?? false)
                ? FcTone.success
                : FcTone.neutral,
            title: battery.title,
            subtitle: battery.subtitle,
          ),
        if (isAndroid)
          FcRow(
            icon: FcIcon.connection,
            iconTone: FcTone.neutral,
            title: words.serverReliability,
            subtitle: [
              for (final choice in _choices(words))
                if (choice.value == chosen) choice.title,
            ].firstOrNull,
            busy: isBusy(),
            onTap: () => unawaited(_choose(chosen)),
          ),
        if (isFree != null)
          FcRow(
            icon: FcIcon.battery,
            iconTone: isFree ? FcTone.neutral : FcTone.needsYou,
            title: words.phoneBattery,
            subtitle: isFree
                ? words.phoneBatteryFree
                : words.phoneBatteryRestricted,
            subtitleTone: isFree ? null : FcTone.needsYou,
            onTap: () {
              final outside = ref.read(outsideProvider);
              unawaited(
                attempt(
                  context,
                  isFree
                      ? outside.openSystemSettings
                      : outside.askForBackground,
                ),
              );
            },
          ),
        // An iPhone has it next to the state of the server, at the top.
        if (isAndroid)
          FcRow(
            icon: FcIcon.appearance,
            iconTone: FcTone.neutral,
            title: words.serverDim,
            subtitle: words.serverDimWhy,
            onTap: () => context.cover(const ServerModeCover()),
          ),
        if (run?.outage case final outage?)
          FcRow(
            icon: FcIcon.warning,
            iconTone: FcTone.neutral,
            title: words.noticeOutage,
            subtitle: wordsOfOutage(outage, words, When.of(context)),
          )
        else if (stop != null)
          FcRow(
            icon: FcIcon.warning,
            iconTone: FcTone.neutral,
            title: words.phoneStopped,
            subtitle: _why(stop, words, When.of(context)),
          ),
        FcRow(
          icon: FcIcon.info,
          iconTone: FcTone.neutral,
          title: words.serverAdvice,
          subtitle: words.serverAdviceWhy,
          onTap: () => showPluggedInAdvice(context),
        ),
      ],
    );
  }
}
