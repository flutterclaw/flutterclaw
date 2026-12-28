import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

import '../../app/parts/attempt.dart';

/// Reads the routines of machines and remembers how that went, so that an empty
/// list is not mistaken for one that is still on its way.
///
/// A machine that is not connected yet, such as this phone right after the app
/// has started, is asked again as soon as it is.
final class RoutineLoads extends ChangeNotifier {
  final Map<String, StreamSubscription<MachineLink>> _links = {};
  final Set<String> _reading = {};
  final Map<String, Trouble> _troubles = {};
  bool _isDisposed = false;

  /// Whether the answer of [machine] is still on its way.
  bool isPending(Machine machine) =>
      _reading.contains(machine.id) ||
      _troubles.containsKey(machine.id) &&
          switch (machine.link.value) {
            LinkConnecting() || LinkWaiting() => true,
            _ => false,
          };

  /// Whether [machine] could not be read, and nothing is going to change that
  /// by itself.
  bool hasFailed(Machine machine) =>
      _troubles.containsKey(machine.id) && !isPending(machine);

  /// Reads once per machine. Call it for every machine that is shown.
  void ensure(Machine machine) {
    if (_links.containsKey(machine.id)) return;
    _links[machine.id] = machine.link.changes.listen((link) {
      if (!_troubles.containsKey(machine.id)) return;
      if (link.isUp) {
        unawaited(read(machine));
      } else {
        notifyListeners();
      }
    });
    unawaited(read(machine));
  }

  /// Reads again. Does not notify before the answer is there, so it may be
  /// called while a page is being built.
  Future<void> read(Machine machine) async {
    final book = machine.routines;
    if (book == null || !_reading.add(machine.id)) return;
    final wasUp = machine.link.value.isUp;
    try {
      // A book may tell its listeners at once, which a build does not allow.
      await Future<void>.value();
      await book.refresh();
      _troubles.remove(machine.id);
    } on Exception catch (error, trace) {
      _troubles[machine.id] = troubleOf(error, trace);
    } finally {
      _reading.remove(machine.id);
      if (!_isDisposed) notifyListeners();
    }
    // It has connected while the question was on its way.
    final canAskAgain = !wasUp && machine.link.value.isUp && !_isDisposed;
    if (canAskAgain && _troubles.containsKey(machine.id)) await read(machine);
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final link in _links.values) {
      unawaited(link.cancel());
    }
    super.dispose();
  }
}
