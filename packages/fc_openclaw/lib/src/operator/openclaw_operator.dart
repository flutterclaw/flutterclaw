import 'package:fc_core/fc_core.dart';

import '../connection/openclaw_connection.dart';
import '../connection/profile.dart';
import '../models/system.dart';
import '../wire/timers.dart';
import 'catalog_api.dart';
import 'cron_api.dart';
import 'device_api.dart';
import 'inbox.dart';
import 'session_api.dart';

/// Everything a person does with a remote gateway.
///
/// Wraps a connection in the operator role. Make one for each connection, before
/// that starts, or an answer already being written can lack its beginning. It
/// neither starts nor closes the connection.
final class OpenClawOperator {
  OpenClawOperator(this.connection, {TimerFactory timers = systemTimer})
    : sessions = SessionApi(connection),
      cron = CronApi(connection),
      catalog = CatalogApi(connection),
      devices = DeviceApi(connection),
      approvals = ApprovalInbox(connection, timers: timers),
      questions = QuestionInbox(connection, timers: timers) {
    if (connection.profile is! OperatorProfile) {
      throw ArgumentError.value(connection.profile.role, 'role');
    }
  }

  final OpenClawConnection connection;
  final SessionApi sessions;
  final CronApi cron;
  final CatalogApi catalog;
  final DeviceApi devices;
  final ApprovalInbox approvals;
  final QuestionInbox questions;

  /// Who is connected, after every change. The list at the start is in the
  /// gateway's welcome.
  Stream<List<PresenceEntry>> get presence => connection.events
      .where((e) => e.event.name == 'presence')
      .map(
        (e) => [
          for (final p in e.event.data.objects('presence'))
            PresenceEntry.fromJson(p),
        ],
      );

  /// The gateway's reports on itself, about once a minute.
  Stream<GatewayHealth> get health => connection.events
      .where((e) => e.event.name == 'health')
      .map((e) => GatewayHealth.fromJson(e.event.data));

  /// Releases what this object holds; the connection stays as it is.
  Future<void> close() async {
    await approvals.close();
    await questions.close();
  }
}
