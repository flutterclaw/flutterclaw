import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show TimerFactory, systemTimer;
import 'package:logging/logging.dart';

import '../api/asks.dart';
import '../api/chat.dart';
import '../api/fleet.dart';
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../finder/address_finder.dart';
import '../outbox/sqlite_outbox.dart';
import '../ports/key_store.dart';
import '../ports/loans.dart';
import '../ports/managed_machine.dart';
import '../ports/stepped_sign_in.dart';
import '../store/client_db.dart';
import '../store/kept_files.dart';
import '../store/sqlite_memory.dart';
import 'client_paths.dart';
import 'first_sign_in.dart';
import 'machine_book.dart';
import 'machine_keys.dart';
import 'member.dart';
import 'merged_asks.dart';
import 'merged_feed.dart';
import 'readdressing.dart';
import 'roster.dart';
import 'wake_keeper.dart';

export 'roster.dart' show phoneMachineId;

final Logger _log = Logger('fc.client.fleet');

/// The [Fleet] of this app.
///
/// It starts as if the app were in the background: set [isForeground] when the
/// first screen is there.
final class LocalFleet implements Fleet {
  /// There is an agent on this phone if [factories] has an entry for
  /// [MachineKind.phone]. [ownPorts] are those where that agent can be reached
  /// from outside of the app.
  LocalFleet({
    required ClientPaths paths,
    required this._factories,
    required this._keyStore,
    required this._deviceName,
    required this._appVersion,
    required this._isAndroid,
    this._loans,
    this._clock = const SystemClock(),
    Set<int> Function() ownPorts = _noPorts,
    AddressFinder? finder,
    TimerFactory startTimer = systemTimer,
  }) : _db = ClientDb.open(paths.database),
       _finder =
           finder ??
           AddressFinder(
             userAgent: 'FlutterClaw/$_appVersion',
             clock: _clock,
             ownPorts: ownPorts,
           ) {
    final files = KeptFiles(paths.outbox, passing: paths.passing);
    _memory = SqliteMemory(
      _db,
      files: files,
      clock: _clock,
      onChatForgotten: (chat) => _outbox.forgetChat(chat),
    )..isForeground = false;
    _outbox = SqliteOutbox(
      _db,
      files: files,
      clock: _clock,
      onBorn: _adopt,
      onWork: (machineId) => _keeper.need(machineId),
    );
    _keeper = WakeKeeper(
      isSendingTo: _outbox.isSendingTo,
      clock: _clock,
      startTimer: startTimer,
    );
    _roster = Roster(
      db: _db,
      keyStore: _keyStore,
      memory: _memory,
      outbox: _outbox,
      keeper: _keeper,
      clock: _clock,
      create: _create,
    );
    _load();
    _working = _outbox.machinesWithWork.value;
    _work = _outbox.machinesWithWork.changes.listen((working) {
      // What has been sent may have kept a machine from resting.
      for (final machineId in _working.difference(working)) {
        _keeper.need(machineId, wakes: false);
      }
      _working = working;
    });
  }

  static Set<int> _noPorts() => const {};

  final Map<MachineKind, MachineFactory> _factories;
  final KeyStore _keyStore;
  final String _deviceName;
  final String _appVersion;
  final bool _isAndroid;
  final Loans? _loans;
  final Clock _clock;
  final ClientDb _db;
  final AddressFinder _finder;
  late final SqliteMemory _memory;
  late final SqliteOutbox _outbox;
  late final WakeKeeper _keeper;
  late final Roster _roster;

  late final MergedAsks _asks = MergedAsks(_roster.machines);
  late final StreamSubscription<Set<String>> _work;
  Set<String> _working = const {};

  /// Those that are going on, by the address of the machine.
  final Map<String, FirstSignIn> _signIns = {};

  void _load() {
    final phone = _factories[MachineKind.phone];
    final rows = _roster.book.read();
    if (phone != null) {
      final row = rows.firstWhereOrNull((row) => row.$1.id == phoneMachineId);
      _roster.join(
        _roster.make(
          MachineRecord(
            id: phoneMachineId,
            kind: MachineKind.phone,
            address: '',
            name: row?.$1.name,
            addedAt: row?.$1.addedAt ?? _clock.now(),
          ),
        ),
      );
    }
    for (final (record, membership) in rows) {
      if (record.id == phoneMachineId) continue;
      if (membership != Membership.known) {
        _roster.see(_roster.forget(record, _roster.keysOf(record.keyId)));
        continue;
      }
      try {
        _roster.join(_roster.make(record));
      } on Exception catch (error, stack) {
        // One bad entry must not take the others along.
        _log.severe('Cannot load a machine: ${error.runtimeType}', null, stack);
      }
    }
    for (final keyId in _roster.book.strayKeys()) {
      _roster.see(_roster.keysOf(keyId).forget());
    }
    _roster.publish();
    _outbox.machinesWithWork.value.forEach(_keeper.need);
  }

  void _adopt(ChatRef temporary, ChatRef real) {
    try {
      _memory.adopt(temporary, real);
    } on Exception catch (error, stack) {
      // The chat is read again from the machine.
      _log.warning('Cannot rename a chat: ${error.runtimeType}', null, stack);
    }
  }

  ManagedMachine _create(MachineRecord record, MachineKeys keys) {
    final factory =
        _factories[record.kind] ??
        (throw Trouble(TroubleKind.unsupported, detail: record.kind.name));
    return factory(
      record,
      MachineContext(
        keys: keys,
        memory: _memory,
        outbox: _outbox,
        deviceName: _deviceName,
        appVersion: _appVersion,
        isAndroid: _isAndroid,
        loans: _loans,
        busyChanged: () => _keeper.need(record.id, wakes: false),
      ),
    );
  }

  @override
  void move(String machineId, int to) => _roster.move(machineId, to);

  @override
  Live<List<Machine>> get machines => _roster.machines;

  @override
  Machine? find(String machineId) => _roster.members[machineId]?.machine;

  /// Whether the user has this machine, also when it could not be loaded. What
  /// others keep of a machine may be deleted only when this says no.
  bool knows(String machineId) => _roster.book.has(machineId);

  @override
  SignIn signIn(
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    final secret = key ?? found.secret;
    final known = _roster.members.values.firstWhereOrNull(
      (member) =>
          member.record.kind == found.kind &&
          member.record.address == found.address,
    );
    if (known != null) {
      return signInAgain(
        known.record.id,
        way,
        key: secret,
        openBrowser: openBrowser,
      );
    }
    // Whoever tries again does not want the first try any more.
    _signIns[found.address]?.cancel();
    final Member member;
    try {
      member = _roster.meet(found);
    } on Exception catch (error, stack) {
      _log.warning('Cannot sign in: ${error.runtimeType}', null, stack);
      return FirstSignIn.failed(
        error is Trouble
            ? error
            : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
      );
    }
    final result = FirstSignIn(
      begin: () =>
          member.machine.signIn(way, key: secret, openBrowser: openBrowser),
      machine: member.machine,
      join: () {
        _roster.book.write(member.record, Membership.known);
        _roster.join(member);
        // The user can be in the browser still, and it is connected already.
        _keeper.need(member.record.id);
        _roster.publish();
        _signIns.remove(found.address);
      },
      discard: () {
        _keeper.remove(member.record.id);
        _roster.see(_roster.part(member));
        _signIns.remove(found.address);
      },
    );
    if (result.isGoingOn) _signIns[found.address] = result;
    return result;
  }

  @override
  SignIn signInAgain(
    String machineId,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    final member = _roster.members[machineId];
    if (member == null) {
      return FirstSignIn.failed(const Trouble(TroubleKind.notFound));
    }
    return member.machine.signIn(way, key: key, openBrowser: openBrowser);
  }

  @override
  SignIn readdress(
    String machineId,
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    final member = _roster.members[machineId];
    if (member == null || machineId == phoneMachineId) {
      return FirstSignIn.failed(const Trouble(TroubleKind.notFound));
    }
    final isAnother = _roster.members.values.any(
      (other) => other != member && other.record.address == found.address,
    );
    if (found.kind != member.record.kind || isAnother) {
      return FirstSignIn.failed(const Trouble(TroubleKind.otherMachine));
    }
    final readdressing = Readdressing(_roster, _finder, _memory);
    return SteppedSignIn(
      (tell, cancel) async => tell(
        SignInDone(
          way == SignInWay.none
              ? await readdressing.withKnownKey(member, found, cancel)
              : await readdressing.withNewSignIn(
                  member,
                  found,
                  (stranger) => stranger.signIn(
                    way,
                    key: key ?? found.secret,
                    openBrowser: openBrowser,
                  ),
                  tell: tell,
                  cancel: cancel,
                ),
        ),
      ),
      failed: (error) => SignInFailed(
        error is Trouble
            ? error
            : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
      ),
    );
  }

  @override
  Future<void> rename(String machineId, String name) async {
    final member = _roster.members[machineId];
    if (member == null) throw const Trouble(TroubleKind.notFound);
    final clean = name.trim();
    member.record = member.record.copyWith(
      name: () => clean.isEmpty ? null : clean,
    );
    _roster.book.write(member.record, Membership.known);
    member.machine.name = clean;
  }

  @override
  Future<void> remove(String machineId) async {
    if (machineId == phoneMachineId) {
      throw const Trouble(TroubleKind.unsupported);
    }
    final member = _roster.members[machineId];
    if (member == null) return;
    // From here on it never comes back, whatever happens to the app.
    _roster.book.write(member.record, Membership.leaving);
    _roster.members.remove(machineId);
    _keeper.remove(machineId);
    _roster.publish();
    _outbox.forgetMachine(machineId);
    final farewell = _roster.part(member);
    _roster.see(farewell);
    await farewell;
  }

  /// This phone gets agents that are all new. Forgets everything about those it
  /// had: chats, drafts and messages that were not sent.
  Future<void> forgetPhone() async {
    final old = _roster.members.remove(phoneMachineId);
    if (old == null) return;
    _keeper.remove(phoneMachineId);
    _roster.publish();
    await old.close();
    if (_roster.isClosed) return;
    _outbox
      ..forgetMachine(phoneMachineId)
      ..meet(phoneMachineId);
    _memory
      ..forgetMachine(phoneMachineId)
      ..meet(phoneMachineId);
    final record = MachineRecord(
      id: phoneMachineId,
      kind: MachineKind.phone,
      address: '',
      addedAt: _clock.now(),
    );
    _roster.book.delete(phoneMachineId);
    // This phone comes first.
    final others = {..._roster.members};
    _roster.members.clear();
    _roster.join(_roster.make(record));
    _roster.members.addAll(others);
    _roster.publish();
  }

  @override
  ChatFeed chats(ChatFilter filter) => MergedFeed(_roster.machines, filter);

  @override
  Live<List<Ask>> get asks => _asks;

  @override
  Future<FoundMachine> identify(String input) =>
      _finder.identify(input, isOnline: _keeper.isOnline ?? true);

  @override
  Stream<Checkup> examine(String machineId) =>
      _roster.members[machineId]?.machine.examine() ??
      Stream.error(const Trouble(TroubleKind.notFound));

  @override
  set isForeground(bool value) {
    // Before the machines connect and take what is too old.
    if (value) _outbox.expire();
    _keeper.isForeground = value;
    _memory.isForeground = value;
    if (!value) {
      // The app can be suspended at any moment from now on.
      _memory.flush();
    }
  }

  @override
  void networkChanged({required bool isOnline}) =>
      _keeper.networkChanged(isOnline: isOnline);

  @override
  void saveMemory() => _keeper.restNow();

  @override
  Future<void> close() async {
    if (_roster.isClosed) return;
    _roster.isClosed = true;
    _keeper.close();
    _asks.close();
    unawaited(_work.cancel());
    for (final signIn in _signIns.values.toList()) {
      signIn.cancel();
    }
    await Future.wait([
      for (final member in _roster.members.values) member.close(),
      ..._roster.farewells,
    ]);
    _roster.machines.close();
    _outbox.close();
    _memory.flush();
    _db.close();
  }
}
