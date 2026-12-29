import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/outage.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/outside.dart';
import '../../../words/words.dart';

/// Whether Android holds the app back to save battery, which decides how soon
/// messages arrive, the way to the setting, and why the agents stopped when the
/// phone ended them. Takes no room where nobody can tell.
class BackgroundRow extends ConsumerStatefulWidget {
  const BackgroundRow({super.key});

  @override
  ConsumerState<BackgroundRow> createState() => _BackgroundRowState();
}

class _BackgroundRowState extends ConsumerState<BackgroundRow> {
  bool? _isFree;
  UnwantedStop? _stop;
  Outage? _outage;

  /// The user may come back from the settings.
  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: () => unawaited(_look()),
  );

  @override
  void initState() {
    super.initState();
    _life;
    unawaited(_look());
  }

  Future<void> _look() async {
    final outside = ref.read(outsideProvider);
    final isFree = await outside.isFreeInBackground();
    final stop = await outside.lastUnwantedStop();
    final outage = (await outside.serviceRun())?.outage;
    if (!mounted) return;
    setState(() {
      _isFree = isFree;
      _stop = stop;
      _outage = outage;
    });
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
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
    final isFree = _isFree;
    if (isFree == null) return const SizedBox(width: double.infinity);
    return FcSection(
      header: words.phoneBackground,
      footer: isFree ? null : words.phoneBackgroundHow,
      children: [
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
                isFree ? outside.openSystemSettings : outside.askForBackground,
              ),
            );
          },
        ),
        if (_outage case final outage?)
          FcRow(
            icon: FcIcon.warning,
            title: words.noticeOutage,
            subtitle: wordsOfOutage(outage, words, When.of(context)),
          )
        else if (_stop case final stop?)
          FcRow(
            icon: FcIcon.warning,
            title: words.phoneStopped,
            subtitle: _why(stop, words, When.of(context)),
          ),
      ],
    );
  }
}
