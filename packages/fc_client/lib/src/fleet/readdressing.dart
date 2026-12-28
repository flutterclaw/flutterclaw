import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/fleet.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../finder/address_finder.dart';
import '../ports/managed_machine.dart';
import '../ports/memory.dart';
import 'machine_keys.dart';
import 'member.dart';

/// What the fleet does while a machine gets another address.
abstract interface class MovingPlace {
  /// Null after it was removed.
  Member? memberOf(String machineId);

  /// Begins with a stranger at the address of [found], who is not in the list.
  Member meet(FoundMachine found);

  /// Signs out as the stranger and forgets who that was.
  void partFrom(Member stranger);

  /// Goes on with the machine of [record] in place of the object there was, and
  /// connects. With [stranger] its keys are used from now on.
  Future<Member> replace(MachineRecord record, {Member? stranger});
}

/// Leads a machine to another address.
final class Readdressing {
  const Readdressing(this._place, this._finder, this._memory);

  /// So many of the chats this phone remembers are looked for.
  static const int _compared = 5;

  final MovingPlace _place;
  final AddressFinder _finder;
  final ClientMemory _memory;

  /// With the key that this phone has. It is only sent after a proof that the
  /// same machine is there.
  Future<Machine> withKnownKey(
    Member member,
    FoundMachine found,
    CancelToken cancel,
  ) async {
    if (!await _isProven(member, found)) {
      throw const Trouble(
        TroubleKind.signInNeeded,
        detail: 'Nothing proves that this is the same machine',
      );
    }
    _check(member, cancel);
    final before = member.record;
    final moved = await _place.replace(before.copyWith(address: found.address));
    try {
      await _connected(moved.machine, cancel);
      return moved.machine;
    } on Object {
      if (_place.memberOf(before.id) == moved) {
        // The name can be a new one by now.
        await _place.replace(moved.record.copyWith(address: before.address));
      }
      rethrow;
    }
  }

  /// With a new sign-in, as if the machine were a new one. Nothing that belongs
  /// to the known one goes there before it is clear who that is.
  Future<Machine> withNewSignIn(
    Member member,
    FoundMachine found,
    SignIn Function(ManagedMachine stranger) signIn, {
    required void Function(SignInState state) tell,
    required CancelToken cancel,
  }) async {
    final stranger = _place.meet(found);
    var isKept = false;
    try {
      await _follow(signIn(stranger.machine), tell, cancel);
      tell(const SignInConnecting());
      final known = [
        for (final chat in _memory.chats(
          member.record.id,
          const ChatFilter(),
          limit: _compared * 2,
        ))
          if (!chat.ref.isUnborn) chat.ref,
      ];
      final chats = known.take(_compared).toList();
      if (chats.isNotEmpty &&
          await cancel.race(stranger.machine.hasAnyOf(chats)) == false) {
        throw const Trouble(TroubleKind.otherMachine);
      }
      _check(member, cancel);
      final moved = await _place.replace(
        member.record.copyWith(
          address: found.address,
          keyId: stranger.record.keyId,
        ),
        stranger: stranger,
      );
      isKept = true;
      return moved.machine;
    } finally {
      if (!isKept) _place.partFrom(stranger);
    }
  }

  void _check(Member member, CancelToken cancel) {
    cancel.throwIfCancelled();
    if (_place.memberOf(member.record.id) != member) {
      throw const Trouble(TroubleKind.changed);
    }
  }

  Future<bool> _isProven(Member member, FoundMachine found) async {
    final before = Uri.parse(member.record.address);
    final after = Uri.parse(found.address);
    // Whoever listens there got the key at the old address as well.
    if (before.host.toLowerCase() == after.host.toLowerCase() &&
        (_isEncrypted(after) || !_isEncrypted(before))) {
      return true;
    }
    final certificate = await member.machine.pinnedCertificate;
    return certificate != null &&
        _isEncrypted(after) &&
        await _finder.isPinnedAt(after, certificate);
  }

  static bool _isEncrypted(Uri address) =>
      const {'https', 'wss'}.contains(address.scheme);

  static Future<void> _follow(
    SignIn signIn,
    void Function(SignInState state) tell,
    CancelToken cancel,
  ) async {
    final done = Completer<void>();
    void look(SignInState state) {
      if (done.isCompleted) return;
      switch (state) {
        case SignInDone():
          done.complete();
        case SignInFailed(:final trouble):
          done.completeError(trouble);
        case SignInConnecting() ||
            SignInInBrowser() ||
            SignInWaitsForApproval():
          tell(state);
      }
    }

    final states = signIn.state.changes.listen(look);
    look(signIn.state.value);
    try {
      await cancel.race(done.future);
    } on CancelledException {
      signIn.cancel();
      rethrow;
    } finally {
      done.future.ignore();
      await states.cancel();
    }
  }

  /// Waits for the first outcome of the attempt to connect.
  static Future<void> _connected(Machine machine, CancelToken cancel) async {
    final done = Completer<void>();
    void look(MachineLink link) {
      if (done.isCompleted) return;
      switch (link) {
        case LinkUp():
          done.complete();
        case LinkBlocked(:final trouble) || LinkWaiting(:final trouble):
          done.completeError(trouble);
        case LinkNoNetwork():
          done.completeError(const Trouble(TroubleKind.offline));
        case LinkResting() || LinkConnecting():
      }
    }

    final links = machine.link.changes.listen(look);
    look(machine.link.value);
    try {
      await cancel.race(done.future);
    } finally {
      done.future.ignore();
      await links.cancel();
    }
  }
}

/// Keys that a machine takes along when it goes on with the sign-in of a
/// [stranger]. An OpenClaw gateway knows this phone by a new identity then, so
/// nothing of the old one is of use.
Future<void> takeKeysAlong(Member member, MachineKeys stranger) async {
  if (member.record.kind == MachineKind.hermes) {
    await stranger.takeMissing(member.keys);
  }
}
