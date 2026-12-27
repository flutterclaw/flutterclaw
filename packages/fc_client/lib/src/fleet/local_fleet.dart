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
import 'wake_keeper.dart';

final Logger _log = Logger('fc.client.fleet');

/// The id of the machine inside this app.
const String phoneMachineId = 'phone';

/// The [Fleet] of this app.
///
/// It starts as if the app were in the background: set [isForeground] when the
/// first screen is there.
final class LocalFleet implements Fleet {
  /// There is an agent on this phone if [factories] has an entry for
  /// [MachineKind.phone].
  LocalFleet({
    required ClientPaths paths,
    required this._factories,
    required this._keyStore,
    required this._deviceName,
    required this._appVersion,
    required this._isAndroid,
    this._loans,
    this._clock = const SystemClock(),
    AddressFinder? finder,
    TimerFactory startTimer = systemTimer,
  }) : _db = ClientDb.open(paths.database),
       _finder =
           finder ??
           AddressFinder(userAgent: 'FlutterClaw/$_appVersion', clock: _clock) {
    final files = KeptFiles(paths.outbox);
    _book = MachineBook(_db);
    _memory = SqliteMemory(
      _db,
      files: files,
      clock: _clock,
      onChatForgotten: (chat) => _outbox.forgetChat(chat),
    );
    _outbox = SqliteOutbox(
      _db,
      files: files,
      passing: paths.passing,
      clock: _clock,
      onBorn: _adopt,
      onWork: (machineId) => _keeper.need(machineId),
    );
    _keeper = WakeKeeper(
      isSendingTo: _outbox.isSendingTo,
      clock: _clock,
      startTimer: startTimer,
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

  final Map<MachineKind, MachineFactory> _factories;
  final KeyStore _keyStore;
  final String _deviceName;
  final String _appVersion;
  final bool _isAndroid;
  final Loans? _loans;
  final Clock _clock;
  final ClientDb _db;
  final AddressFinder _finder;
  late final MachineBook _book;
  late final SqliteMemory _memory;
  late final SqliteOutbox _outbox;
  late final WakeKeeper _keeper;

  final LiveValue<List<Machine>> _machines = LiveValue(const []);
  late final MergedAsks _asks = MergedAsks(_machines);
  final Map<String, Member> _members = {};
  late final StreamSubscription<Set<String>> _work;
  Set<String> _working = const {};

  /// Those that are going on, by the address of the machine.
  final Map<String, FirstSignIn> _signIns = {};

  /// Machines that are being forgotten.
  final Set<Future<void>> _farewells = {};
  bool _isClosed = false;

  void _load() {
    final phone = _factories[MachineKind.phone];
    final rows = _book.read();
    if (phone != null) {
      final row = rows.firstWhereOrNull((row) => row.$1.id == phoneMachineId);
      _join(
        _make(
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
        _see(_forget(record, _keysOf(record.id)));
        continue;
      }
      try {
        _join(_make(record));
      } on Exception catch (error, stack) {
        // One bad entry must not take the others along.
        _log.severe('Cannot load a machine: ${error.runtimeType}', null, stack);
      }
    }
    _publish();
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

  void _see(Future<void> farewell) {
    _farewells.add(farewell);
    unawaited(farewell.whenComplete(() => _farewells.remove(farewell)));
  }

  MachineKeys _keysOf(String machineId) =>
      MachineKeys(_keyStore, _db, machineId);

  /// Throws a [Trouble] for a kind this app has no code for.
  Member _make(MachineRecord record) {
    final factory =
        _factories[record.kind] ??
        (throw Trouble(TroubleKind.unsupported, detail: record.kind.name));
    final keys = _keysOf(record.id);
    final machine = factory(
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
    return Member(record, machine, keys);
  }

  void _join(Member member) {
    _members[member.record.id] = member;
    _keeper.add(
      member.machine,
      neverRests: member.record.kind == MachineKind.phone,
    );
  }

  void _publish() => _machines.value = List.unmodifiable([
    for (final member in _members.values) member.machine,
  ]);

  @override
  Live<List<Machine>> get machines => _machines;

  @override
  Machine? find(String machineId) => _members[machineId]?.machine;

  @override
  SignIn signIn(
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    final secret = key ?? found.secret;
    final known = _members.values.firstWhereOrNull(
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
    final record = MachineRecord(
      id: newUuidHex(),
      kind: found.kind,
      address: found.address,
      addedAt: _clock.now(),
    );
    final Member member;
    try {
      // First of all, so that a sudden end leaves no key behind.
      _book.write(record, Membership.joining);
      member = _make(record);
    } on Exception catch (error, stack) {
      _log.warning('Cannot sign in: ${error.runtimeType}', null, stack);
      _book.delete(record.id);
      return FirstSignIn.failed(
        error is Trouble
            ? error
            : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
      );
    }
    _keeper.inform(member.machine);
    final result = FirstSignIn(
      begin: () =>
          member.machine.signIn(way, key: secret, openBrowser: openBrowser),
      machine: member.machine,
      join: () {
        _book.write(record, Membership.known);
        _join(member);
        // The user can be in the browser still, and it is connected already.
        _keeper.need(record.id);
        _publish();
        _signIns.remove(found.address);
      },
      discard: () {
        _keeper.remove(record.id);
        _see(_part(member));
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
    final member = _members[machineId];
    if (member == null) {
      return FirstSignIn.failed(const Trouble(TroubleKind.notFound));
    }
    return member.machine.signIn(way, key: key, openBrowser: openBrowser);
  }

  @override
  Future<void> rename(String machineId, String name) async {
    final member = _members[machineId];
    if (member == null) throw const Trouble(TroubleKind.notFound);
    final clean = name.trim();
    final old = member.record;
    member.record = MachineRecord(
      id: old.id,
      kind: old.kind,
      address: old.address,
      addedAt: old.addedAt,
      name: clean.isEmpty ? null : clean,
    );
    _book.write(member.record, Membership.known);
    member.machine.name = clean;
  }

  @override
  Future<void> remove(String machineId) async {
    if (machineId == phoneMachineId) {
      throw const Trouble(TroubleKind.unsupported);
    }
    final member = _members[machineId];
    if (member == null) return;
    // From here on it never comes back, whatever happens to the app.
    _book.write(member.record, Membership.leaving);
    _members.remove(machineId);
    _keeper.remove(machineId);
    _publish();
    _outbox.forgetMachine(machineId);
    final farewell = _part(member);
    _see(farewell);
    await farewell;
  }

  /// This phone gets agents that are all new. Forgets everything about those it
  /// had: chats, drafts and messages that were not sent.
  Future<void> forgetPhone() async {
    final old = _members.remove(phoneMachineId);
    if (old == null) return;
    _keeper.remove(phoneMachineId);
    _publish();
    await old.close();
    if (_isClosed) return;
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
    _book.delete(phoneMachineId);
    // This phone comes first.
    final others = {..._members};
    _members.clear();
    _join(_make(record));
    _members.addAll(others);
    _publish();
  }

  /// Ends what [member] does, on the machine as well if it can be reached.
  Future<void> _part(Member member) async {
    await member.signOut();
    await member.close();
    await _forget(member.record, member.keys);
  }

  Future<void> _forget(MachineRecord record, MachineKeys keys) async {
    if (_db.isClosed) return;
    _outbox.forgetMachine(record.id);
    _memory.forgetMachine(record.id);
    // Otherwise the entry stays, and the next start tries again.
    if (await keys.forget() && !_db.isClosed) _book.delete(record.id);
  }

  @override
  ChatFeed chats(ChatFilter filter) => MergedFeed(_machines, filter);

  @override
  Live<List<Ask>> get asks => _asks;

  @override
  Future<FoundMachine> identify(String input) =>
      _finder.identify(input, isOnline: _keeper.isOnline ?? true);

  @override
  Stream<Checkup> examine(String machineId) =>
      _members[machineId]?.machine.examine() ??
      Stream.error(const Trouble(TroubleKind.notFound));

  @override
  set isForeground(bool value) {
    // Before the machines connect and take what is too old.
    if (value) _outbox.expire();
    _keeper.isForeground = value;
    if (!value) {
      // The app can be suspended at any moment from now on.
      _memory.flush();
    }
  }

  @override
  void networkChanged({required bool isOnline}) =>
      _keeper.networkChanged(isOnline: isOnline);

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _keeper.close();
    _asks.close();
    unawaited(_work.cancel());
    for (final signIn in _signIns.values.toList()) {
      signIn.cancel();
    }
    await Future.wait([
      for (final member in _members.values) member.close(),
      ..._farewells,
    ]);
    _machines.close();
    _outbox.close();
    _memory.flush();
    _db.close();
  }
}
