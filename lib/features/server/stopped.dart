import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../this_phone/parts/phone_state.dart';
import 'background.dart';
import 'power_mode.dart';

/// Whether the agents should answer all the time and do not, because somebody or
/// the phone has stopped them. Only for use while building.
bool watchIsStopped(
  BuildContext context,
  WidgetRef ref,
  Background background,
) {
  final settings = ref.watch(thisPhoneProvider).settings;
  settings.all.watch(context);
  final server = ref.watch(serverWatchProvider);
  final isServed = server.isServed.watch(context);
  final condition = server.condition.watch(context);
  return PhoneLook.watch(context, ref).isReady &&
      background.isKnown &&
      !isServed &&
      PowerMode.of(settings).isDue(condition);
}
