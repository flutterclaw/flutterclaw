import 'package:fc_client/fc_client.dart' show OpenClawLoan;
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart'
    show NodeHandler, NodeHandlers, NodeOperation, NodePlatform, RunRequest;

import '../../consent/borrower.dart';
import '../../consent/lending_rules.dart';
import 'openclaw_calendar.dart';
import 'openclaw_desk.dart';
import 'openclaw_device.dart';
import 'openclaw_notices.dart';
import 'openclaw_people.dart';
import 'openclaw_permissions.dart';
import 'openclaw_pictures.dart';
import 'openclaw_places.dart';
import 'openclaw_reminders.dart';
import 'openclaw_shell.dart';

/// This phone as a node of one OpenClaw gateway.
///
/// A command is offered as long as the rules do not switch it off, also when
/// the system has not been asked for its permission yet: the owner of the
/// gateway approves the list, and would have to again if it grew.
final class PhoneOpenClawLoan implements OpenClawLoan {
  PhoneOpenClawLoan(this._desk);

  final OpenClawDesk _desk;

  @override
  final NodeHandlers handlers = NodeHandlers();

  @override
  Map<String, bool> permissions = const {};

  @override
  bool Function(RunRequest run) wasAllowed = (_) => false;

  /// Follows [rules]. What is switched off is gone at once.
  void update(LendingRules rules) {
    void offer<P, R>(
      NodeOperation<P, R> operation,
      LentAction action,
      NodeHandler<P, R> handler,
    ) {
      if (_desk.phone.abilities.contains(action.ability) &&
          rules.accessTo(action) != Access.off) {
        handlers.on(operation, handler);
      } else {
        handlers.remove(operation);
      }
    }

    OpenClawDevice(_desk).offer(offer);
    OpenClawPictures(_desk).offer(offer);
    OpenClawPlaces(_desk).offer(offer);
    OpenClawPeople(_desk).offer(offer);
    OpenClawCalendar(_desk).offer(offer);
    OpenClawReminders(_desk).offer(offer);
    OpenClawNotices(_desk).offer(offer);
    if (_desk.shell case final shell?) {
      OpenClawShell(_desk, shell, (run) => wasAllowed(run)).offer(offer);
    }
    permissions = nodePermissions(_desk.phone, rules);
  }

  /// What the gateway can see.
  String get outline {
    final profile = handlers.profile(
      _desk.phone.facts.isAndroid ? NodePlatform.android : NodePlatform.ios,
      permissions: permissions,
    );
    return canonicalJson({
      'commands': profile.commands,
      'caps': profile.caps,
      'permissions': profile.permissions,
    });
  }
}
