import 'dart:async';

import 'package:fc_phone/fc_phone.dart' show PhoneReadings;
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/services/outside.dart';
import '../../app/services/server_watch.dart';

/// What the system does with the app while nobody looks at it, and how the
/// phone is.
@immutable
final class Background {
  const Background({
    this.isFree,
    this.run,
    this.stop,
    this.readings,
    this.isKnown = false,
  });

  /// See [Outside.isFreeInBackground].
  final bool? isFree;
  final ServiceRun? run;
  final UnwantedStop? stop;
  final PhoneReadings? readings;

  /// False until the phone has answered.
  final bool isKnown;
}

/// Asks the phone when the page opens, when the user comes back from the
/// settings, and when the service starts or ends. Never by a clock.
class WithBackground extends ConsumerStatefulWidget {
  const WithBackground({required this.builder, super.key});

  final Widget Function(BuildContext context, Background background) builder;

  @override
  ConsumerState<WithBackground> createState() => _WithBackgroundState();
}

class _WithBackgroundState extends ConsumerState<WithBackground> {
  Background _background = const Background();
  int _look = 0;

  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: () => unawaited(_ask()),
  );
  late final List<StreamSubscription<Object?>> _listening;

  @override
  void initState() {
    super.initState();
    _life;
    final phone = ref.read(thisPhoneProvider);
    _listening = [
      for (final Live<Object?> live in [
        ref.read(serverWatchProvider).isServed,
        // Charging and heat change it.
        phone.energy,
      ])
        live.changes.listen((_) => unawaited(_ask())),
    ];
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final look = ++_look;
    final outside = ref.read(outsideProvider);
    final (isFree, stop, run, readings) = await (
      outside.isFreeInBackground(),
      outside.lastUnwantedStop(),
      outside.serviceRun(),
      _readings(),
    ).wait;
    if (!mounted || look != _look) return;
    setState(
      () => _background = Background(
        isFree: isFree,
        run: run,
        stop: stop,
        readings: readings,
        isKnown: true,
      ),
    );
  }

  Future<PhoneReadings?> _readings() async {
    try {
      return await ref.read(phoneProvider).readings();
    } on Exception {
      // The page has enough to tell without them.
      return null;
    }
  }

  @override
  void dispose() {
    _life.dispose();
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _background);
}
