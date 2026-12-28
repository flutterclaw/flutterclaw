import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../local/this_phone.dart';
import '../services/app_services.dart';

/// What the user should know about the connection to a machine. That is less than
/// there is to know: a short interruption is nobody's business.
enum LinkMood {
  /// Connected, or not needed at the moment, or gone for less than two seconds.
  fine,

  /// Gone for a moment. A small word below the title.
  brief,

  /// Gone for longer than ten seconds. What this means for the user is said
  /// where they write.
  gone,

  /// This phone has no network.
  offline,

  /// Nothing will happen until the user does something.
  blocked;

  /// Whether the user has been told that the machine cannot be reached.
  bool get isAway => switch (this) {
    fine || brief => false,
    gone || offline || blocked => true,
  };
}

/// The mood of the machine with an id.
final linkMoodProvider = Provider.autoDispose.family<Live<LinkMood>, String>((
  ref,
  machineId,
) {
  final mood = LiveValue(LinkMood.fine);
  ref.onDispose(mood.close);
  final machine = ref.watch(fleetProvider).find(machineId);
  if (machine == null) return mood;

  final timers = <Timer>[];
  void stopWaiting() {
    for (final timer in timers) {
      timer.cancel();
    }
    timers.clear();
  }

  void waitFor(LinkMood last) {
    if (timers.isNotEmpty || mood.value != LinkMood.fine) {
      // Already told, or about to be.
      if (mood.value == LinkMood.blocked) mood.value = LinkMood.brief;
      return;
    }
    timers
      ..add(
        Timer(const Duration(seconds: 2), () => mood.value = LinkMood.brief),
      )
      ..add(Timer(const Duration(seconds: 10), () => mood.value = last));
  }

  void look(MachineLink link) {
    switch (link) {
      case LinkUp() || LinkResting():
        stopWaiting();
        mood.value = LinkMood.fine;
      case LinkBlocked():
        stopWaiting();
        mood.value = LinkMood.blocked;
      case LinkNoNetwork():
        stopWaiting();
        mood.value = LinkMood.offline;
      case LinkConnecting() || LinkWaiting():
        if (mood.value == LinkMood.offline) mood.value = LinkMood.fine;
        waitFor(LinkMood.gone);
    }
  }

  final data = ref.watch(thisPhoneProvider).storage.data;
  bool isFull() => data.value.isFull;

  void lookAtPhone(PhoneState state) {
    switch (state) {
      // Whatever is asked would be refused.
      case PhoneReady() when isFull():
        stopWaiting();
        mood.value = LinkMood.blocked;
      case PhoneReady():
        look(machine.link.value);
      case PhoneStarting():
        waitFor(LinkMood.gone);
      case PhoneMovingIn():
        stopWaiting();
        mood.value = LinkMood.gone;
      case PhoneBroken():
        stopWaiting();
        mood.value = LinkMood.blocked;
    }
  }

  final subscriptions = <StreamSubscription<Object?>>[];
  if (machine.kind == MachineKind.phone) {
    final state = ref.watch(thisPhoneProvider).state;
    lookAtPhone(state.value);
    subscriptions
      ..add(state.changes.listen(lookAtPhone))
      ..add(data.changes.listen((_) => lookAtPhone(state.value)))
      ..add(machine.link.changes.listen((_) => lookAtPhone(state.value)));
  } else {
    look(machine.link.value);
    subscriptions.add(machine.link.changes.listen(look));
  }
  ref.onDispose(() {
    stopWaiting();
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
  });
  return mood;
});
