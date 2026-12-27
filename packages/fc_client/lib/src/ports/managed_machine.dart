import '../api/fleet.dart';
import '../api/machine.dart';
import 'key_store.dart';
import 'memory.dart';
import 'outbox.dart';

/// What the fleet does with a machine besides showing it.
abstract interface class ManagedMachine implements Machine {
  /// Connects and stays connected until [rest].
  void wake();

  /// Closes the connection. Everything else stays as it is.
  Future<void> rest();

  /// Whether [rest] would interrupt something: a turn the user waits for, a
  /// message on its way, or work this phone does for the machine.
  bool get isBusy;

  /// Slower and rarer attempts to connect while the app is not on the screen.
  set isForeground(bool value);

  void networkChanged({required bool isOnline});

  set name(String value);

  /// Starts a sign-in, also while the machine is not signed in or not added yet.
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser});

  /// Ends the sign-in on the machine, if it can be reached, and deletes the keys.
  Future<void> signOut();

  /// Looks at the connection step by step.
  Stream<Checkup> examine();

  Future<void> close();
}

/// What a machine needs from its surroundings.
final class MachineContext {
  const MachineContext({
    required this.keys,
    required this.memory,
    required this.outbox,
    required this.deviceName,
    required this.appVersion,
    required this.isAndroid,
  });

  final KeyStore keys;
  final ClientMemory memory;
  final Outbox outbox;

  /// Name of this phone, for the lists of devices on the machines.
  final String deviceName;
  final String appVersion;
  final bool isAndroid;
}
