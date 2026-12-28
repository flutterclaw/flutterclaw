import 'dart:async';

import 'package:meta/meta.dart';

import 'asks.dart';
import 'chat.dart';
import 'live.dart';
import 'machine.dart';
import 'trouble.dart';

/// All machines the app knows, and what they have in common.
///
/// The app tells it about the screen and the network; the fleet decides who has
/// to be connected. With the app in the background, a machine stays connected
/// only while a turn the user waits for runs or this phone is lent to it.
abstract interface class Fleet {
  /// This phone first, then in the order the user chose.
  Live<List<Machine>> get machines;

  Machine? find(String machineId);

  /// Signs in to a machine that was found and adds it to [machines]. [key] is
  /// for [SignInWay.key]; [openBrowser] for [SignInWay.browser].
  SignIn signIn(
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  });

  /// The same for a machine that is known, whose sign-in ended.
  SignIn signInAgain(
    String machineId,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  });

  /// The machine [machineId] is now at the address that was [found]. Its chats,
  /// drafts, unsent messages and rights stay.
  ///
  /// With [SignInWay.none] the key this phone has is used there. That needs a
  /// proof that comes before the key: the same host, not less encrypted than
  /// before, or the certificate that a setup code named. Without one it fails
  /// with [TroubleKind.signInNeeded], and the user signs in there in another
  /// [way]. If the chats this phone remembers are not there then, it fails with
  /// [TroubleKind.otherMachine]. A failure leaves everything as it was.
  SignIn readdress(
    String machineId,
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  });

  Future<void> rename(String machineId, String name);

  /// Puts a machine at the place [to] of [machines]. This phone stays first.
  void move(String machineId, int to);

  /// Signs out if that is possible, and forgets everything this phone keeps of
  /// it: chats, drafts, unsent messages and keys.
  Future<void> remove(String machineId);

  /// Chats of all machines in one list.
  ChatFeed chats(ChatFilter filter);

  /// What waits for the user on any machine, oldest first.
  Live<List<Ask>> get asks;

  /// Finds out what kind of machine an address, a link, a setup code or a
  /// scanned code belongs to. Throws a [Trouble].
  Future<FoundMachine> identify(String input);

  /// Looks for the reason why a machine cannot be used, step by step. Emits a
  /// report after every step.
  Stream<Checkup> examine(String machineId);

  /// The app is on the screen, or not any more.
  set isForeground(bool value);

  /// The system reported another network, or none.
  void networkChanged({required bool isOnline});

  /// The system runs out of memory. While the app is in the background, machines
  /// with nothing to do give up their connection at once.
  void saveMemory();

  Future<void> close();
}

/// Shows a page to the user, preferably in a sheet that closes by itself.
typedef OpenBrowser = Future<void> Function(Uri page);

/// A sign-in that is going on.
abstract interface class SignIn {
  Live<SignInState> get state;

  /// Gives up. Nothing is remembered.
  void cancel();
}

@immutable
sealed class SignInState {
  const SignInState();
}

final class SignInConnecting extends SignInState {
  const SignInConnecting();
}

/// The user has to finish in the browser.
final class SignInInBrowser extends SignInState {
  const SignInInBrowser({this.number});

  /// To compare with the one on the other screen, if the machine shows one.
  final String? number;
}

/// Somebody has to accept this phone on the machine.
final class SignInWaitsForApproval extends SignInState {
  const SignInWaitsForApproval({this.requestId, this.command});

  final String? requestId;

  /// What to type there.
  final String? command;
}

final class SignInDone extends SignInState {
  const SignInDone(this.machine);

  final Machine machine;
}

final class SignInFailed extends SignInState {
  const SignInFailed(this.trouble);

  final Trouble trouble;
}

enum SignInWay {
  /// In the browser.
  browser,

  /// With a key that is typed or scanned.
  key,

  /// Somebody accepts this phone on the machine.
  approval,

  /// The setup code that was given is enough.
  setupCode,

  /// Nothing is needed.
  none,
}

/// The answer to "what is at this address?".
@immutable
final class FoundMachine {
  const FoundMachine({
    required this.kind,
    required this.address,
    required this.name,
    this.version,
    this.ways = const [],
    this.secret,
    this.isEncrypted = true,
    this.warning,
  });

  final MachineKind kind;

  /// Complete, with scheme and port.
  final String address;
  final String name;
  final String? version;

  /// How to get in, best first.
  final List<SignInWay> ways;

  /// The key or the setup code that was part of the input. Never shown.
  final String? secret;

  /// Others on the network could read along when it is not.
  final bool isEncrypted;

  /// Something to know before going on.
  final Trouble? warning;

  @override
  String toString() => 'FoundMachine(${kind.name}, $address)';
}

/// In the order in which they are examined.
enum CheckStep { network, address, encryption, program, signIn, version }

enum CheckResult { pending, ok, failed, skipped }

/// A look at the connection to a machine.
@immutable
final class Checkup {
  const Checkup({required this.steps, this.problem, this.isDone = false});

  final Map<CheckStep, CheckResult> steps;

  /// The first thing that is wrong. The app offers one remedy for it.
  final Trouble? problem;
  final bool isDone;
}
