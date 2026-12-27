import 'dart:async';

import 'package:fc_client/fc_client.dart' show HermesLoan, Loans, OpenClawLoan;

/// What this phone lends, before that is known: the calendars are read first,
/// and nothing of the app has to wait for them. Until then nothing is lent.
final class LateLoans implements Loans {
  final StreamController<String> _changes = StreamController.broadcast();
  StreamSubscription<String>? _subscription;
  Loans? _loans;

  /// Everything goes to [loans] from here on. Machines in [lentTo] that have
  /// connected already are told.
  void use(Loans loans, {required Iterable<String> lentTo}) {
    _loans = loans;
    _subscription = loans.changes.listen(_changes.add);
    lentTo.forEach(_changes.add);
  }

  @override
  HermesLoan? toHermes(String machineId) => _loans?.toHermes(machineId);

  @override
  OpenClawLoan? toOpenClaw(String machineId) => _loans?.toOpenClaw(machineId);

  @override
  Stream<String> get changes => _changes.stream;

  Future<void> close() async {
    await _subscription?.cancel();
    await _changes.close();
  }
}
