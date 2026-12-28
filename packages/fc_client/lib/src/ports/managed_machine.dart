import 'package:meta/meta.dart';

import '../api/chat.dart';
import '../api/fleet.dart';
import '../api/machine.dart';
import 'key_store.dart';
import 'loans.dart';
import 'memory.dart';
import 'outbox.dart';

/// What the fleet does with a machine besides showing it.
abstract interface class ManagedMachine implements Machine {
  /// Connects and stays connected until [rest]. Can be called while [rest] is
  /// still going on.
  void wake();

  /// Closes the connection. Everything else stays as it is.
  Future<void> rest();

  /// Whether [rest] would interrupt something: a turn the user waits for, a
  /// message on its way, or work this phone does for the machine. The machine
  /// calls [MachineContext.busyChanged] when that ends.
  bool get isBusy;

  /// Slower and rarer attempts to connect while the app is not on the screen.
  set isForeground(bool value);

  void networkChanged({required bool isOnline});

  /// Chosen by the user. An empty one goes back to the name the machine gives
  /// itself.
  set name(String value);

  /// Starts a sign-in, also while the machine is not signed in or not added yet.
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser});

  /// Whether the machine has any of [chats], which name chats that were seen on
  /// it in the past. Null when none of them says anything: every gateway of
  /// OpenClaw has a main chat. Throws a [Trouble].
  Future<bool?> hasAnyOf(List<ChatRef> chats);

  /// What the certificate of the machine has to be, if that is known. Nobody
  /// else can have it.
  Future<String?> get pinnedCertificate;

  /// Ends the sign-in on the machine, if it can be reached, and deletes the keys.
  Future<void> signOut();

  /// Looks at the connection step by step.
  Stream<Checkup> examine();

  Future<void> close();
}

/// What this phone remembers of a machine besides its chats and keys.
@immutable
final class MachineRecord {
  const MachineRecord({
    required this.id,
    required this.kind,
    required this.address,
    required this.addedAt,
    this.name,
    String? keyId,
  }) : keyId = keyId ?? id;

  /// Random; it stays when the address changes.
  final String id;

  /// Under which its keys are kept. Another one than [id] after somebody signed
  /// in at another address: those keys come from there.
  final String keyId;
  final MachineKind kind;

  /// Complete, with scheme and port, and without anything secret.
  final String address;

  /// Chosen by the user. Null for the name the machine gives itself.
  final String? name;
  final DateTime addedAt;

  MachineRecord copyWith({
    String? Function()? name,
    String? address,
    String? keyId,
  }) => MachineRecord(
    id: id,
    kind: kind,
    address: address ?? this.address,
    addedAt: addedAt,
    name: name == null ? this.name : name(),
    keyId: keyId ?? this.keyId,
  );
}

/// Makes the object for a machine that is known, or that somebody is about to
/// sign in to. Nothing is connected yet.
typedef MachineFactory = ManagedMachine Function(
  MachineRecord record,
  MachineContext context,
);

/// What a machine needs from its surroundings.
final class MachineContext {
  const MachineContext({
    required this.keys,
    required this.memory,
    required this.outbox,
    required this.deviceName,
    required this.appVersion,
    required this.isAndroid,
    this.loans,
    this.busyChanged = _nobodyCares,
  });

  static void _nobodyCares() {}

  final KeyStore keys;
  final ClientMemory memory;
  final Outbox outbox;

  /// Name of this phone, for the lists of devices on the machines.
  final String deviceName;
  final String appVersion;
  final bool isAndroid;

  /// To be called when [ManagedMachine.isBusy] has become false, so that the
  /// connection can rest in the background without anybody asking for it.
  final void Function() busyChanged;

  /// Null where this phone lends nothing to anybody, as in tests.
  final Loans? loans;
}
