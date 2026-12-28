import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

/// This phone as a device of agents on other machines: what they may use, and
/// the code that carries it out. `fc_phone` implements it.
///
/// A machine asks for its loan when it connects and again when [changes] names
/// it. It does the talking; every request is checked behind these objects.
abstract interface class Loans {
  /// Null while the user lends nothing to [machineId].
  HermesLoan? toHermes(String machineId);

  OpenClawLoan? toOpenClaw(String machineId);

  /// Emits the id of a machine whose loan began, ended or changed. Broadcast.
  Stream<String> get changes;
}

abstract interface class HermesLoan {
  /// The data each agent may ask for, by profile. Agents that are missing get
  /// none.
  Map<String, DeviceSharing> get sharing;
  DeviceCapabilities get capabilities;
  DeviceJournal get journal;

  /// The shell of this phone. Null while no agent may use it.
  DeviceBridge? get shell;
}

abstract interface class OpenClawLoan {
  /// The commands this phone offers. An agent of an OpenClaw server is not named
  /// in a request, so the decisions are about the whole server.
  NodeHandlers get handlers;

  /// Permissions of the system, in the words of the node protocol.
  Map<String, bool> get permissions;

  /// Tells whether the user has allowed exactly this command a moment ago, on a
  /// card of the server in this app. True once for each answer.
  set wasAllowed(bool Function(RunRequest run) test);
}
