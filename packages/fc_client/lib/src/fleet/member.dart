import 'package:logging/logging.dart';

import '../ports/managed_machine.dart';
import 'machine_keys.dart';

final Logger _log = Logger('fc.client.fleet');

/// A machine of the fleet with what belongs to it.
final class Member {
  Member(this.record, this.machine, this.keys);

  /// How long a machine may take to say goodbye.
  static const Duration _limit = Duration(seconds: 5);

  MachineRecord record;
  final ManagedMachine machine;
  final MachineKeys keys;

  /// Also ends when the machine cannot be reached.
  Future<void> signOut() => _within('sign out', machine.signOut);

  Future<void> close() => _within('close', machine.close);

  static Future<void> _within(
    String what,
    Future<void> Function() action,
  ) async {
    try {
      await action().timeout(_limit);
    } on Exception catch (error) {
      _log.info('A machine could not $what: ${error.runtimeType}');
    }
  }
}
