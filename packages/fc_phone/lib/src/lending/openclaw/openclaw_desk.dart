import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart'
    show
        NodeCommandException,
        NodeInvocation,
        NodeOperation,
        NodePermissionState;

import '../../consent/borrower.dart';
import '../../consent/lending_gate.dart';
import '../../consent/lending_refused.dart';
import '../../consent/lending_request.dart';
import '../../consent/lending_rules.dart';
import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../tools/support/local_zone.dart';
import '../lending_failure.dart';
import '../loan_activity.dart';
import '../shell/borrowed_shell.dart';
import 'openclaw_permissions.dart';

/// What the commands for one OpenClaw gateway need, and the one way through the
/// gate with errors in the words of the node protocol.
final class OpenClawDesk {
  OpenClawDesk({
    required this.machineId,
    required this.phone,
    required this.gate,
    required this.activity,
    required this.clock,
    required this.zone,
    required this.nameOf,
    required this.shell,
    required this.phrases,
  });

  final String machineId;
  final Phone phone;
  final LendingGate gate;
  final LoanActivity activity;
  final Clock clock;
  final LocalZone zone;
  final String Function(Borrower borrower) nameOf;
  final BorrowedShell? shell;
  final PhrasesNow phrases;

  /// For the cards.
  Phrases get say => phrases();

  /// The gateway does not name the agent, so the rules of the machine hold.
  late final Borrower borrower = Borrower(machineId, null);

  String get askedBy => nameOf(borrower);

  DateTime local(DateTime instant) => zone.dateTime(instant);

  /// Does [act] through the gate. [area] is the first word of the codes such
  /// as `CONTACTS_PERMISSION_REQUIRED`.
  Future<R> pass<R>(
    NodeArea area,
    NodeInvocation invocation,
    LentAction action,
    Future<R> Function(LendingRules rules, CancelToken cancel) act, {
    String? detail,
    DateTime? from,
    DateTime? to,
    Future<String?> Function(LendingRules rules)? describe,
    bool isAllowed = false,
  }) => activity.during(() async {
    try {
      return await gate.pass(
        LendingRequest(
          borrower: borrower,
          action: action,
          detail: detail,
          from: from,
          to: to,
          chatId: invocation.sessionKey,
          isAllowed: isAllowed,
        ),
        act,
        cancel: invocation.cancel,
        describe: describe,
      );
    } on LendingRefused catch (refused) {
      throw NodeCommandException(
        area.codeOfRefusal(refused.refusal),
        refused.message,
      );
    } on PhoneUnavailable catch (error) {
      throw _unavailable(area, action.ability, error);
    } on PhoneFailed catch (error) {
      throw NodeCommandException(area.unavailable, error.message);
    } on LendingFailure catch (error) {
      throw NodeCommandException(area.invalid, error.message);
    }
  });

  NodeCommandException _unavailable(
    NodeArea area,
    PhoneAbility ability,
    PhoneUnavailable error,
  ) {
    final message = error.message;
    final isUndecided = phone.permission(ability) == PermissionState.notAsked;
    return switch (error.obstacle) {
      Obstacle.notAllowed || Obstacle.needsScreen
          when area == NodeArea.notifications &&
              (error.obstacle == Obstacle.notAllowed || isUndecided) =>
        NodeCommandException('NOT_AUTHORIZED', 'notifications. $message'),
      Obstacle.notAllowed || Obstacle.needsScreen
          when area.hasPermission &&
              (error.obstacle == Obstacle.notAllowed || isUndecided) =>
        NodeCommandException.permission(
          area.word,
          message,
          capabilities: permissionNamesOf(
            ability,
            isAndroid: phone.facts.isAndroid,
          ),
          state: isUndecided
              ? NodePermissionState.notDetermined
              : NodePermissionState.denied,
        ),
      Obstacle.needsScreen => NodeCommandException(
        area == NodeArea.location
            ? 'LOCATION_BACKGROUND_UNAVAILABLE'
            : 'NODE_BACKGROUND_UNAVAILABLE',
        message,
      ),
      Obstacle.switchedOff when area == NodeArea.location =>
        NodeCommandException('LOCATION_DISABLED', message),
      Obstacle.busy when area == NodeArea.camera => NodeCommandException(
        'CAMERA_BUSY',
        message,
      ),
      _ => NodeCommandException(area.unavailable, message),
    };
  }
}

/// Offers [operation] while [isOffered] says so.
typedef Offer = void Function<P, R>(
  NodeOperation<P, R> operation,
  LentAction action,
  Future<R> Function(P params, NodeInvocation invocation) handler,
);

/// A family of commands with error codes of its own.
enum NodeArea {
  camera('CAMERA'),
  photos('PHOTOS'),
  location('LOCATION'),
  motion('MOTION'),
  pedometer('PEDOMETER'),
  contacts('CONTACTS'),
  calendar('CALENDAR'),
  reminders('REMINDERS'),
  notifications('NOTIFICATIONS', hasPermission: false),
  apps('INSTALLED_APPS', hasPermission: false),
  device('DEVICE', hasPermission: false),
  shell('SYSTEM_RUN', hasPermission: false);

  const NodeArea(this._name, {this.hasPermission = true});

  final String _name;
  final bool hasPermission;

  /// The first word of `..._PERMISSION_REQUIRED`. Both motion commands have the
  /// same permission.
  String get word => this == pedometer ? 'MOTION' : _name;

  String get unavailable => switch (this) {
    photos ||
    location ||
    motion ||
    pedometer ||
    contacts ||
    calendar => '${_name}_UNAVAILABLE',
    _ => 'UNAVAILABLE',
  };

  /// For arguments that make no sense.
  String get invalid => switch (this) {
    contacts || calendar || reminders => '${_name}_INVALID',
    _ => 'INVALID_REQUEST',
  };

  String codeOfRefusal(Refusal refusal) => switch (this) {
    shell => 'SYSTEM_RUN_DENIED',
    camera when refusal == Refusal.notShared => 'CAMERA_DISABLED',
    location when refusal == Refusal.notShared => 'LOCATION_DISABLED',
    apps when refusal == Refusal.notShared => 'INSTALLED_APPS_SHARING_DISABLED',
    _ => 'UNAVAILABLE',
  };
}
