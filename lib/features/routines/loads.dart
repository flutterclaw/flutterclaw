import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

import '../../app/parts/attempt.dart';

/// Reads the routines of machines and remembers how that went, so that an empty
/// list is not mistaken for one that is still on its way.
final class RoutineLoads extends ChangeNotifier {
  final Set<String> _asked = {};
  final Set<String> _pending = {};
  final Map<String, Trouble> _troubles = {};
  bool _isDisposed = false;

  /// Whether the answer of [machineId] is still on its way.
  bool isPending(String machineId) => _pending.contains(machineId);

  /// Why the last attempt for [machineId] failed, or null.
  Trouble? troubleOfMachine(String machineId) => _troubles[machineId];

  /// Reads once per machine. Call it for every machine that is shown.
  void ensure(Machine machine) {
    if (_asked.add(machine.id)) read(machine);
  }

  /// Reads again. Does not notify before the answer is there, so it may be
  /// called while a page is being built.
  Future<void> read(Machine machine) async {
    final book = machine.routines;
    if (book == null || !_pending.add(machine.id)) return;
    _asked.add(machine.id);
    try {
      // A book may tell its listeners at once, which a build does not allow.
      await Future<void>.value();
      await book.refresh();
      _troubles.remove(machine.id);
    } on Exception catch (error, trace) {
      _troubles[machine.id] = troubleOf(error, trace);
    } finally {
      _pending.remove(machine.id);
      if (!_isDisposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
