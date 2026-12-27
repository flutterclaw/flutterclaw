import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_request.dart';
import '../../phone/phone_error.dart';
import '../../tools/health/health_summary.dart';
import '../lending_failure.dart';
import 'hermes_capabilities.dart';

/// Health records.
final class HermesBody {
  HermesBody(this._desk);

  final HermesDesk _desk;

  /// Categories the system has asked the user about since the app started.
  /// Asking again would show its page at every request.
  final Set<HealthMetric> _askedToRead = {};
  final Set<HealthMetric> _askedToLog = {};

  static const String _notShared =
      'The user does not share these health categories with you.';

  Future<DeviceData> read(ReadHealth operation, HermesCall call) {
    final readable = call.sharing.readableHealth;
    final wanted = operation.metrics?.intersection(readable) ?? readable;
    if (wanted.isEmpty) throw const LendingFailure(_notShared);
    // Before the user is asked for something that cannot be read.
    final interval = HealthSummary.intervalFor(
      operation.start,
      operation.end,
      operation.interval,
    );
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.readHealth,
        detail: [for (final metric in wanted) metric.wireName].join(', '),
        from: operation.start,
        to: operation.end,
      ),
      (rules, cancel) async {
        final metrics = wanted.intersection(rules.scope.healthMetrics);
        if (metrics.isEmpty) throw const LendingFailure(_notShared);
        await _request(read: metrics);
        return HealthSummary(_desk.phone.health, zone: _desk.zone).read(
          start: _desk.zone.dateTime(operation.start),
          end: _desk.zone.dateTime(operation.end),
          metrics: metrics,
          interval: interval,
          cancel: cancel,
        );
      },
      cancel: call.cancel,
    );
  }

  Future<DeviceData> log(LogHealth operation, HermesCall call) {
    final entries = operation.entries;
    if (entries.isEmpty || entries.length > 20) {
      throw const LendingFailure('Log between 1 and 20 entries at a time.');
    }
    for (final HealthEntry(:metric, :value) in entries) {
      if (!metric.canLog || !value.isFinite || value <= 0 || value > 1000000) {
        throw LendingFailure(
          'The value of "${metric.wireName}" cannot be logged.',
        );
      }
    }
    final food = operation.food == null
        ? null
        : limitedText(operation.food!, 'food', 200);
    final metrics = {for (final entry in entries) entry.metric};
    _checkLoggable(metrics, call.sharing.loggableHealth);
    final now = _desk.clock.now();
    final at = operation.date;
    if (at != null &&
        (at.isAfter(now.add(const Duration(days: 1))) ||
            at.isBefore(now.subtract(const Duration(days: 367))))) {
      throw const LendingFailure('"date" must be within the last year.');
    }
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.logHealth,
        detail: cardLines([
          food,
          for (final HealthEntry(:metric, :value) in entries)
            '${metric.wireName}: ${_number(value)} ${metric.unit}',
        ]),
        from: at,
      ),
      (rules, cancel) async {
        _checkLoggable(metrics, rules.scope.healthMetrics);
        await _request(log: metrics);
        cancel.throwIfCancelled();
        await _desk.phone.health.log(
          entries,
          at: at == null ? null : _desk.zone.dateTime(at),
          food: food,
        );
        return const DoneData();
      },
      cancel: call.cancel,
    );
  }

  static void _checkLoggable(
    Set<HealthMetric> metrics,
    Set<HealthMetric> allowed,
  ) {
    final missing = metrics.difference(allowed);
    if (missing.isEmpty) return;
    throw LendingFailure(
      'You may not log ${missing.map((m) => m.wireName).join(', ')}.',
    );
  }

  /// The system has a permission for every category.
  Future<void> _request({
    Set<HealthMetric> read = const {},
    Set<HealthMetric> log = const {},
  }) async {
    final health = _desk.phone.health;
    final missing = read.difference(await health.shared());
    final toRead = missing.difference(_askedToRead);
    final toLog = log.difference(_askedToLog);
    if (toRead.isEmpty && toLog.isEmpty) return;
    if (!_desk.phone.isOnScreen) {
      // Some of them can be read, and what can be logged is not known.
      if (toRead.length < read.length || read.isEmpty) return;
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The user has to allow this health data first. Ask them to open '
        'FlutterClaw and try again.',
      );
    }
    _askedToRead.addAll(toRead);
    _askedToLog.addAll(toLog);
    await health.request(read: toRead, log: toLog);
  }

  static String _number(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';
}
