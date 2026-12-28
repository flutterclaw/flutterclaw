import 'dart:async';

import 'package:fc_client/fc_client.dart' show Loans;
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../consent/borrower.dart';
import '../consent/lending_gate.dart';
import '../consent/lending_request.dart';
import '../consent/lending_rules.dart';
import '../consent/lending_store.dart';
import '../consent/visible_text.dart';
import '../phone/ability.dart';
import '../phone/personal.dart';
import '../phone/phone.dart';
import '../phone/phone_error.dart';
import '../tools/support/local_zone.dart';
import 'hermes/hermes_capabilities.dart';
import 'hermes/hermes_shell.dart';
import 'hermes/phone_hermes_loan.dart';
import 'loan_activity.dart';
import 'openclaw/openclaw_desk.dart';
import 'openclaw/phone_openclaw_loan.dart';
import 'shell/borrowed_shell.dart';
import 'shell/lendable_shell.dart';

/// What this phone lends to agents on other machines, as the user has decided.
///
/// One for the app. It follows the rules, the permissions of the system and the
/// calendars, and answers every request through one [LendingGate].
final class PhoneLoans implements Loans {
  PhoneLoans._({
    required this._phone,
    required this._store,
    required AskAboutLending ask,
    required this._nameOf,
    required this._isOwn,
    required this._source,
    required this._clock,
    required this._zone,
    required this._phrases,
    required Duration longestWait,
  }) : gate = LendingGate(
         phone: _phone,
         book: _store.book,
         history: _store.history,
         ask: ask,
         clock: _clock,
         phrases: _phrases,
         longestWait: longestWait,
       ) {
    if (_source case final source?) {
      _shell = BorrowedShell(source, isAllowed: _mayUseShell);
    }
    _subscriptions = [
      _store.book.changes.listen(_onRules),
      _phone.changes.listen((_) => unawaited(_onPhone())),
    ];
  }

  /// Begins to lend.
  ///
  /// [ask] shows the card for a request. [nameOf] says who asks, for what the
  /// phone shows while it films or notifies. [isOwn] tells the ids of the
  /// server on this phone, which never borrows anything: its agents use tools.
  /// Without [shell] nobody is lent one. The cards are in the language [phrases]
  /// has at that moment.
  static Future<PhoneLoans> start({
    required Phone phone,
    required LendingStore store,
    required AskAboutLending ask,
    required String Function(Borrower borrower) nameOf,
    required bool Function(String machineId) isOwn,
    LendableShell? shell,
    Clock clock = const SystemClock(),
    LocalZone zone = LocalZone.system,
    PhrasesNow phrases = inEnglish,
    Duration longestWait = const Duration(minutes: 10),
  }) async {
    final loans = PhoneLoans._(
      phone: phone,
      store: store,
      ask: ask,
      nameOf: nameOf,
      isOwn: isOwn,
      source: shell,
      clock: clock,
      zone: zone,
      phrases: phrases,
      longestWait: longestWait,
    );
    // The ids of the calendars belong to what a server is told first. Another
    // announcement later would end what waits there.
    await loans._readCalendars();
    return loans;
  }

  static final Logger _log = Logger('fc.phone.lending');

  final Phone _phone;
  final LendingStore _store;
  final String Function(Borrower borrower) _nameOf;
  final bool Function(String machineId) _isOwn;
  final LendableShell? _source;
  final Clock _clock;
  final LocalZone _zone;
  final PhrasesNow _phrases;

  /// The one way to the phone.
  final LendingGate gate;
  BorrowedShell? _shell;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final StreamController<String> _changes = StreamController.broadcast();
  final Map<String, _Machine> _machines = {};
  List<PhoneCalendar>? _calendars;
  bool _isReading = false;
  bool _mustReadAgain = false;
  bool _isClosed = false;

  @override
  Stream<String> get changes => _changes.stream;

  @override
  PhoneHermesLoan? toHermes(String machineId) => _machineOf(machineId)?.hermes;

  @override
  PhoneOpenClawLoan? toOpenClaw(String machineId) =>
      _machineOf(machineId)?.openClaw;

  /// Tells which agents a server has, by their profiles. Without it only the
  /// main agent and those the user has decided something about can ask.
  void setAgents(String machineId, Set<String> profiles) {
    if (_isOwn(machineId)) return;
    final known = _store.knownAgentsOf(machineId);
    if (known.length == profiles.length && known.containsAll(profiles)) return;
    _store.setKnownAgents(machineId, profiles);
    _update(machineId);
  }

  /// Looks again at what does not tell when it changes: the calendars, and
  /// whether the sandbox is installed.
  Future<void> refresh() => _onPhone();

  /// Forgets everything about a machine that was removed, with the files its
  /// agents have in the sandbox. What does not work is left to the next
  /// [forgetOthers], and so is what a crash has interrupted.
  Future<void> forget(String machineId) async {
    await _store.book.beginToForget(machineId);
    await _end(machineId);
    try {
      await _shell?.forget(machineId);
    } on Exception catch (error) {
      _log.warning('Files of a borrower stay for now: ${error.runtimeType}');
      return;
    }
    // The book can be closed as well.
    if (_isClosed) return;
    await _store.book.endForgetting(machineId);
  }

  /// Forgets every machine that something is kept of and that the user does not
  /// have any more, says [isKnown]. For the start of the app: a machine can
  /// have been removed while nobody listened.
  void forgetOthers(bool Function(String machineId) isKnown) {
    for (final machineId in _store.book.machines) {
      if (!isKnown(machineId)) unawaited(forget(machineId));
    }
  }

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await gate.close();
    for (final id in _machines.keys.toList()) {
      await _end(id);
    }
    await _shell?.stop((_) => true);
    unawaited(_changes.close());
  }

  bool _isLent(String machineId) =>
      !_isClosed && !_isOwn(machineId) && _store.book.isLent(machineId);

  bool _mayUseShell(Borrower borrower) =>
      _isLent(borrower.machineId) &&
      _phone.abilities.contains(PhoneAbility.shell) &&
      _store.book.rulesOf(borrower)[PhoneAbility.shell].change != Access.off;

  _Machine? _machineOf(String id) {
    if (!_isLent(id)) return null;
    final known = _machines[id];
    if (known != null) return known;
    final machine = _machines[id] = _make(id);
    machine
      ..update(_store.book.rulesOf(Borrower(id, null)), _calendars)
      ..publish();
    return machine;
  }

  _Machine _make(String id) {
    final activity = LoanActivity(
      clock: _clock,
      publish: () {
        _machines[id]?.publish();
        _tell(id);
      },
    );
    final shell = _shell;
    final source = _source;
    return _Machine(
      activity: activity,
      hermes: PhoneHermesLoan(
        machineId: id,
        desk: HermesDesk(
          phone: _phone,
          gate: gate,
          store: _store,
          clock: _clock,
          zone: _zone,
          phrases: _phrases,
        ),
        activity: activity,
        shell: shell == null || source == null
            ? null
            : HermesShell(
                machineId: id,
                phone: _phone,
                book: _store.book,
                gate: gate,
                shell: shell,
                source: source,
                clock: _clock,
              ),
      ),
      openClaw: PhoneOpenClawLoan(
        OpenClawDesk(
          machineId: id,
          phone: _phone,
          gate: gate,
          activity: activity,
          clock: _clock,
          zone: _zone,
          nameOf: (borrower) =>
              visibleText(_nameOf(borrower), limit: 60, say: _phrases()),
          shell: shell,
          phrases: _phrases,
        ),
      ),
    );
  }

  void _onRules(String machineId) {
    if (_isOwn(machineId)) return;
    unawaited(_shell?.stop((borrower) => !_mayUseShell(borrower)));
    if (_isLent(machineId)) return _update(machineId);
    unawaited(_end(machineId));
    _tell(machineId);
  }

  Future<void> _onPhone() async {
    await _readCalendars();
    if (_isClosed) return;
    _machines.keys.toList().forEach(_update);
  }

  void _update(String machineId) {
    final machine = _machines[machineId];
    // Nobody has asked for the loan, so there is nothing to compare with.
    if (machine == null) return _tell(machineId);
    final change = machine.update(
      _store.book.rulesOf(Borrower(machineId, null)),
      _calendars,
    );
    if (change == LoanChange.none) return;
    machine.activity.announce(isUrgent: change == LoanChange.less);
  }

  void _tell(String machineId) {
    if (!_changes.isClosed) _changes.add(machineId);
  }

  Future<void> _end(String machineId) async {
    final machine = _machines.remove(machineId);
    machine?.activity.close();
    await machine?.hermes.close();
  }

  /// Null while the app may not read them, which nobody is asked for here.
  Future<void> _readCalendars() async {
    if (_isReading) {
      _mustReadAgain = true;
      return;
    }
    _isReading = true;
    try {
      do {
        _mustReadAgain = false;
        final isAllowed =
            _phone.abilities.contains(PhoneAbility.calendar) &&
            switch (_phone.permission(PhoneAbility.calendar)) {
              PermissionState.granted || PermissionState.limited => true,
              PermissionState.notAsked || PermissionState.denied => false,
            };
        _calendars = isAllowed ? await _phone.calendars.list() : null;
      } while (_mustReadAgain && !_isClosed);
    } on PhoneUnavailable {
      _calendars = null;
    } on PhoneFailed {
      // The ones that were there are a better guess than none.
      _log.warning('The calendars could not be read');
    } finally {
      _isReading = false;
    }
  }
}

/// What one machine borrows. Which protocol it speaks is not known here.
final class _Machine {
  _Machine({
    required this.activity,
    required this.hermes,
    required this.openClaw,
  });

  final LoanActivity activity;
  final PhoneHermesLoan hermes;
  final PhoneOpenClawLoan openClaw;
  String _outline = '';

  LoanChange update(LendingRules rules, List<PhoneCalendar>? calendars) {
    final change = hermes.update(calendars: calendars);
    openClaw.update(rules);
    if (change != LoanChange.none) return change;
    return openClaw.outline == _outline ? LoanChange.none : LoanChange.other;
  }

  void publish() {
    hermes.publish();
    _outline = openClaw.outline;
  }
}
