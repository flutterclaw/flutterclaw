import 'package:fc_native/fc_native.dart'
    show NativeExit, NativeServiceRun, NativeServiceStartReason;

import '../../app/services/outside.dart';

/// What the notes of Android and of our service say together: how long the
/// agents have been reachable, and why they were not before.
abstract final class ServiceStory {
  /// Shorter ones are over before somebody notices, such as a restart of the
  /// phone.
  static const Duration least = Duration(minutes: 15);

  /// When only the last look at the service is known, which can be half an hour
  /// before it ended.
  static const Duration leastGuessed = Duration(minutes: 45);

  static ServiceRun of(NativeServiceRun run, NativeExit? exit) => ServiceRun(
    since: _at(run.startedAtMillis),
    start: switch (run.reason) {
      NativeServiceStartReason.app => ServiceStart.app,
      NativeServiceStartReason.boot => ServiceStart.phoneOn,
      NativeServiceStartReason.update => ServiceStart.update,
      NativeServiceStartReason.charger => ServiceStart.charger,
      NativeServiceStartReason.pulse => ServiceStart.recovery,
      NativeServiceStartReason.system => ServiceStart.system,
    },
    outage: _outage(run, exit),
  );

  static Outage? _outage(NativeServiceRun run, NativeExit? exit) {
    final seen = run.goneSinceMillis;
    if (seen == null) return null;
    // An older end belongs to a service that nobody missed.
    final end =
        exit != null &&
            exit.atMillis >= seen &&
            exit.atMillis <= run.startedAtMillis
        ? exit
        : null;
    // They closed the app themselves, in the settings of the phone.
    if (end?.reason == 'user') return null;
    final from = _at(end?.atMillis ?? seen);
    final to = _at(run.startedAtMillis);
    if (to.difference(from) < (end == null ? leastGuessed : least)) return null;
    return Outage(from: from, to: to, reason: _why(run.reason, end?.reason));
  }

  static OutageReason _why(NativeServiceStartReason start, String? end) =>
      switch (end) {
        'memory' => OutageReason.memory,
        'crash' || 'anr' => OutageReason.failure,
        'update' => OutageReason.update,
        // Turning the phone off ends every process.
        _ when start == NativeServiceStartReason.boot => OutageReason.phoneOff,
        _ when start == NativeServiceStartReason.update => OutageReason.update,
        'system' => OutageReason.system,
        _ => OutageReason.unknown,
      };

  static DateTime _at(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis);
}
