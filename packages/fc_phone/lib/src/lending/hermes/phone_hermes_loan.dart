import 'package:fc_client/fc_client.dart' show HermesLoan;
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../phone/personal.dart';
import '../loan_activity.dart';
import 'hermes_capabilities.dart';
import 'hermes_sharing.dart';
import 'hermes_shell.dart';

/// This phone as a device of the agents of one Hermes server.
final class PhoneHermesLoan implements HermesLoan {
  PhoneHermesLoan({
    required this._machineId,
    required this._desk,
    required LoanActivity activity,
    required this._shell,
  }) : journal = _desk.store.journalOf(_machineId) {
    capabilities = HermesCapabilities(_desk, activity, _borrowerOf);
  }

  /// The agent every server has.
  static const String mainAgent = 'default';

  final String _machineId;
  final HermesDesk _desk;
  final HermesShell? _shell;

  /// Whose sharing each object is that was ever handed out. Requests come with
  /// the one that held when they were claimed.
  final Expando<Borrower> _owners = Expando();

  /// What is announced, and what will be.
  Map<String, DeviceSharing> _sharing = const {};
  Map<String, DeviceSharing> _next = const {};
  bool _isShellUsable = false;

  @override
  late final HermesCapabilities capabilities;

  @override
  final DeviceJournal journal;

  @override
  Map<String, DeviceSharing> get sharing => _sharing;

  @override
  DeviceBridge? get shell => _isShellUsable ? _shell?.bridge : null;

  Set<String> get _agents => {
    mainAgent,
    ..._desk.store.knownAgentsOf(_machineId),
    ..._desk.store.book.agentsOf(_machineId),
  };

  Borrower? _borrowerOf(DeviceSharing sharing) {
    final owner = _owners[sharing];
    if (owner != null) return owner;
    final agents = _agents;
    // A copy the client has made while it was announcing a change.
    return agents.length == 1 ? Borrower(_machineId, agents.single) : null;
  }

  /// Follows the rules and the permissions of the system. [calendars] is null
  /// while the app may not read them. Returns what the server has to be told.
  LoanChange update({required List<PhoneCalendar>? calendars}) {
    final agents = _agents;
    _next = {
      for (final agent in agents)
        if (_of(agent, calendars) case final sharing
            when sharing.effectiveGrants.isNotEmpty)
          agent: _same(agent, sharing),
    };
    final isShellUsable = _shell?.update(agents) ?? false;
    final isShellChanged = isShellUsable != _isShellUsable;
    _isShellUsable = isShellUsable;
    if (_sharing.entries.any(
      (entry) => _isLess(_next[entry.key], entry.value),
    )) {
      return LoanChange.less;
    }
    final isSame =
        _next.length == _sharing.length &&
        _next.entries.every((e) => identical(_sharing[e.key], e.value));
    return isSame && !isShellChanged ? LoanChange.none : LoanChange.other;
  }

  /// From now on [sharing] is what the last [update] found.
  void publish() => _sharing = Map.unmodifiable(_next);

  DeviceSharing _of(String agent, List<PhoneCalendar>? calendars) =>
      sharingFrom(
        _desk.store.book.rulesOf(Borrower(_machineId, agent)),
        phone: _desk.phone,
        calendars: calendars,
      );

  /// The object that is out already, if the server would see no difference.
  DeviceSharing _same(String agent, DeviceSharing sharing) {
    for (final known in [_sharing[agent], _next[agent]]) {
      if (known != null && _outline(known) == _outline(sharing)) return known;
    }
    _owners[sharing] = Borrower(_machineId, agent);
    return sharing;
  }

  static String _outline(DeviceSharing sharing) =>
      canonicalJson(sharing.toWire(''));

  /// Whether [after] lets an agent do less than [before].
  static bool _isLess(DeviceSharing? after, DeviceSharing before) {
    if (after == null) return true;
    if (identical(after, before)) return false;
    final kept = {for (final calendar in after.calendars) calendar.id};
    return !after.effectiveGrants.containsAll(before.effectiveGrants) ||
        !after.readableHealth.containsAll(before.readableHealth) ||
        !after.loggableHealth.containsAll(before.loggableHealth) ||
        !after.contactFields.containsAll(before.contactFields) ||
        before.calendars.any(
          (calendar) =>
              calendar.id != allCalendars && !kept.contains(calendar.id),
        );
  }

  Future<void> close() async => _shell?.close();
}

/// How a loan differs from what was announced.
enum LoanChange {
  none,

  /// More, or the same in other words.
  other,

  /// Something was taken back.
  less,
}
