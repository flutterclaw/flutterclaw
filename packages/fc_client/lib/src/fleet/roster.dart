import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/fleet.dart';
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../outbox/sqlite_outbox.dart';
import '../ports/key_store.dart';
import '../ports/managed_machine.dart';
import '../store/client_db.dart';
import '../store/sqlite_memory.dart';
import 'machine_book.dart';
import 'machine_keys.dart';
import 'member.dart';
import 'readdressing.dart';
import 'wake_keeper.dart';

/// The machine inside this app, by its id.
const String phoneMachineId = 'phone';

/// The machines of the fleet while the app runs, together with what is written
/// down about them.
final class Roster implements MovingPlace {
  Roster({
    required this._db,
    required this._keyStore,
    required this._memory,
    required this._outbox,
    required this.keeper,
    required this._clock,
    required this._create,
  }) : book = MachineBook(_db);

  final ClientDb _db;
  final KeyStore _keyStore;
  final SqliteMemory _memory;
  final SqliteOutbox _outbox;
  final WakeKeeper keeper;
  final Clock _clock;

  /// Throws a [Trouble] for a kind this app has no code for.
  final ManagedMachine Function(MachineRecord record, MachineKeys keys) _create;
  final MachineBook book;

  /// In the order in which they are shown.
  final Map<String, Member> members = {};
  final LiveValue<List<Machine>> machines = LiveValue(const []);

  /// Machines that are being forgotten.
  final Set<Future<void>> farewells = {};
  bool isClosed = false;

  /// The fleet is not closed before [farewell] is over.
  void see(Future<void> farewell) {
    farewells.add(farewell);
    unawaited(farewell.whenComplete(() => farewells.remove(farewell)));
  }

  MachineKeys keysOf(String keyId) => MachineKeys(_keyStore, _db, keyId);

  /// Throws a [Trouble] for a kind this app has no code for.
  Member make(MachineRecord record) {
    final keys = keysOf(record.keyId);
    return Member(record, _create(record, keys), keys);
  }

  void join(Member member) {
    members[member.record.id] = member;
    keeper.add(
      member.machine,
      neverRests: member.record.kind == MachineKind.phone,
    );
  }

  void publish() => machines.value = List.unmodifiable([
    for (final member in members.values) member.machine,
  ]);

  @override
  Member? memberOf(String machineId) => members[machineId];

  @override
  Member meet(FoundMachine found) {
    final record = MachineRecord(
      id: newUuidHex(),
      kind: found.kind,
      address: found.address,
      addedAt: _clock.now(),
    );
    // First of all, so that a sudden end leaves no key behind.
    book.write(record, Membership.joining);
    try {
      final member = make(record);
      keeper.inform(member.machine);
      return member;
    } on Exception {
      book.delete(record.id);
      rethrow;
    }
  }

  @override
  void partFrom(Member stranger) {
    keeper.remove(stranger.record.id);
    see(part(stranger));
  }

  @override
  Future<Member> replace(MachineRecord record, {Member? stranger}) async {
    final old = members[record.id]!;
    if (stranger != null) {
      await takeKeysAlong(old, stranger.keys);
      keeper.remove(stranger.record.id);
      await stranger.close();
    }
    keeper.remove(record.id);
    // Two would write to the same place.
    await old.close();
    if (isClosed || members[record.id] != old) {
      throw const Trouble(TroubleKind.changed);
    }
    // It can have got a new name in the meantime.
    final now = record.copyWith(name: () => old.record.name);
    book.move(now, joined: stranger?.record.id);
    if (stranger != null) {
      _memory.forgetMachine(stranger.record.id);
      see(old.keys.forget());
    }
    final next = make(now);
    // Keeps its place among the others.
    join(next);
    keeper.need(record.id);
    publish();
    return next;
  }

  /// See `Fleet.move`.
  void move(String machineId, int to) {
    final moved = members[machineId];
    if (moved == null || machineId == phoneMachineId) return;
    final order = [
      for (final member in members.values)
        if (member != moved) member,
    ];
    final first = members.containsKey(phoneMachineId) ? 1 : 0;
    order.insert(to.clamp(first, order.length), moved);
    members
      ..clear()
      ..addAll({for (final member in order) member.record.id: member});
    book.arrange(members.keys);
    publish();
  }

  /// Ends what [member] does, on the machine as well if it can be reached.
  Future<void> part(Member member) async {
    await member.signOut();
    await member.close();
    await forget(member.record, member.keys);
  }

  Future<void> forget(MachineRecord record, MachineKeys keys) async {
    if (_db.isClosed) return;
    _outbox.forgetMachine(record.id);
    _memory.forgetMachine(record.id);
    // Otherwise the entry stays, and the next start tries again.
    if (await keys.forget() && !_db.isClosed) book.delete(record.id);
  }
}
